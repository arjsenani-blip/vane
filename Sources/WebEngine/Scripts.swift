import Foundation
import WebKit

/// Bundled JavaScript, loaded once.
enum Bundled {
    static func js(_ name: String) -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js", subdirectory: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    static let readability = js("Readability")
    static let readerable = js("Readability-readerable")
    static let purify = js("purify.min")
    static let autofill = js("autofill")
}

/// Isolated worlds: page scripts can't see or tamper with these.
public enum Worlds {
    @MainActor public static let reader = WKContentWorld.world(name: "vane-reader")
    @MainActor public static let cosmetic = WKContentWorld.world(name: "vane-cosmetic")
    @MainActor public static let autofill = WKContentWorld.world(name: "vane-autofill")
    @MainActor public static let media = WKContentWorld.world(name: "vane-media")
}

/// Fingerprinting defenses. These must run in the page world to take effect,
/// so they are detectable; noise is tiny and stable per site and session.
enum Farbling {
    static func source(seed: UInt32, exempt: Set<String> = []) -> String {
        let exemptJSON = String(data: (try? JSONEncoder().encode(exempt.sorted())) ?? Data(), encoding: .utf8) ?? "[]"
        return """
        (() => {
          'use strict';
          // Sites the user switched protection off for (matched on the top page's host).
          const topHost = (location.ancestorOrigins && location.ancestorOrigins.length) ? new URL(location.ancestorOrigins[location.ancestorOrigins.length - 1]).hostname : location.hostname;
          if (\(exemptJSON).some(h => topHost === h || topHost.endsWith('.' + h))) return;
          const seed = \(seed) ^ [...location.hostname.split('.').slice(-2).join('.')].reduce((h, c) => Math.imul(h ^ c.charCodeAt(0), 16777619) >>> 0, 2166136261);
          let s = seed >>> 0;
          const rand = () => { s ^= s << 13; s >>>= 0; s ^= s >> 17; s ^= s << 5; s >>>= 0; return s / 4294967296; };
          const define = (obj, prop, value) => { try { Object.defineProperty(obj, prop, { get: () => value, configurable: true }); } catch (_) {} };

          // Normalize high-entropy hardware hints to common values.
          define(Navigator.prototype, 'hardwareConcurrency', 8);
          if ('deviceMemory' in Navigator.prototype) define(Navigator.prototype, 'deviceMemory', 8);

          // Canvas: flip the low bit of a sparse, seeded set of pixels in the
          // read-out only. The page's canvas is never modified, so repeated
          // reads on one site return the same value.
          const origGetImageData = CanvasRenderingContext2D.prototype.getImageData;
          const origToDataURL = HTMLCanvasElement.prototype.toDataURL;
          const origToBlob = HTMLCanvasElement.prototype.toBlob;
          const farble = (data) => {
            s = seed >>> 0;
            const n = Math.max(1, Math.floor(data.length / 4 / 2000));
            for (let i = 0; i < n; i++) { const p = Math.floor(rand() * (data.length / 4)) * 4; data[p] ^= 1; }
          };
          // Fingerprint tests read small canvases (about 300x150). Bigger reads are
          // video frames, photos and drawings: leave them exact and cheap, so calls,
          // background blur and exports aren't touched.
          const small = (w, h) => w * h > 0 && w * h <= 512 * 512;
          const ctxs = new WeakMap();
          const origGetContext = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function (type, ...a) {
            const ctx = origGetContext.call(this, type, ...a);
            if (ctx && !ctxs.has(this)) ctxs.set(this, type);
            return ctx;
          };
          const noisyCopy = (canvas) => {
            const w = canvas.width, h = canvas.height;
            // Never create a 2D context on a canvas that has none (or a WebGL one): it would break the page's own setup.
            if (!small(w, h) || ctxs.get(canvas) !== '2d') return null;
            const ctx = origGetContext.call(canvas, '2d');
            if (!ctx) return null;
            const img = origGetImageData.call(ctx, 0, 0, w, h);
            farble(img.data);
            const copy = document.createElement('canvas');
            copy.width = w; copy.height = h;
            copy.getContext('2d').putImageData(img, 0, 0);
            return copy;
          };
          CanvasRenderingContext2D.prototype.getImageData = function (x, y, w, h) {
            const img = origGetImageData.call(this, x, y, w, h);
            if (small(img.width, img.height)) farble(img.data);
            return img;
          };
          HTMLCanvasElement.prototype.toDataURL = function (...a) {
            let copy = null;
            try { copy = noisyCopy(this); } catch (_) {}
            return origToDataURL.apply(copy || this, a);
          };
          HTMLCanvasElement.prototype.toBlob = function (...a) {
            let copy = null;
            try { copy = noisyCopy(this); } catch (_) {}
            return origToBlob.apply(copy || this, a);
          };

          // WebGL: report a generic renderer.
          for (const Ctx of [self.WebGLRenderingContext, self.WebGL2RenderingContext]) {
            if (!Ctx) continue;
            const orig = Ctx.prototype.getParameter;
            Ctx.prototype.getParameter = function (p) {
              if (p === 0x9245) return 'Apple Inc.';      // UNMASKED_VENDOR_WEBGL
              if (p === 0x9246) return 'Apple GPU';       // UNMASKED_RENDERER_WEBGL
              return orig.call(this, p);
            };
          }

          // Audio: tiny seeded offset on analysis read-outs.
          if (self.AudioBuffer) {
            const orig = AudioBuffer.prototype.getChannelData;
            // getChannelData returns the live buffer: noise each channel once, or it piles up on every read.
            const done = new WeakMap();
            AudioBuffer.prototype.getChannelData = function (c) {
              const data = orig.call(this, c);
              let set = done.get(this);
              if (!set) { set = new Set(); done.set(this, set); }
              if (set.has(c)) return data;
              set.add(c);
              s = seed >>> 0;
              for (let i = 0; i < data.length; i += 997) data[i] += (rand() - 0.5) * 1e-7;
              return data;
            };
          }
        })();
        """
    }
}

/// Reader extraction: runs in the reader world against a clone of the page.
enum ReaderScript {
    static let extract = """
    (() => {
      if (typeof isProbablyReaderable === 'function' && !isProbablyReaderable(document)) return null;
      const doc = document.cloneNode(true);
      const article = new Readability(doc, { charThreshold: 500 }).parse();
      if (!article || !article.content) return null;
      const clean = DOMPurify.sanitize(article.content, { USE_PROFILES: { html: true }, FORBID_TAGS: ['style', 'form', 'input', 'button', 'iframe'] });
      return { title: article.title || document.title, byline: article.byline || '', site: article.siteName || location.hostname, content: clean, length: article.length || 0 };
    })();
    """

    static let probe = """
    (() => [typeof isProbablyReaderable === 'function' && isProbablyReaderable(document),
            (document.querySelector('link[rel~="icon"]') || {}).href || null])();
    """
}

/// Reports play/pause of any audio or video on the page (media events don't
/// bubble, so listen in the capture phase). Runs isolated from the page.
enum MediaScript {
    static let source = """
    (() => {
      const h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.vaneMedia;
      if (!h) return;
      let last = null, timer = 0;
      const report = () => {
        clearTimeout(timer);
        timer = setTimeout(() => {
          const els = [...document.querySelectorAll('video, audio')];
          const playing = els.find(m => !m.paused && !m.ended && m.readyState > 2 && !m.muted && m.volume > 0);
          // Muted autoplay (hero loops, previews) is decoration, not something to resume.
          const state = playing ? 'playing' : (els.some(m => !m.ended && m.currentTime > 0 && !m.muted && m.volume > 0) ? 'paused' : 'none');
          const kind = playing ? (playing.videoWidth > 0 ? 'video' : 'audio') : '';
          const md = navigator.mediaSession && navigator.mediaSession.metadata;
          const og = document.querySelector('meta[property="og:image"]');
          const art = (md && md.artwork && md.artwork.length ? md.artwork[md.artwork.length - 1].src : '') || (og ? og.content : '');
          const title = (md && md.title) || '';
          const artist = (md && (md.artist || md.album)) || '';
          const m = playing || els.find(m => !m.ended && m.currentTime > 0 && !m.muted && m.volume > 0);
          const ct = m ? m.currentTime : 0, dur = m && isFinite(m.duration) ? m.duration : 0, rate = m ? m.playbackRate : 1;
          const key = state + kind + title + art + Math.round(ct) + Math.round(dur) + rate;
          if (key === last) return;
          last = key;
          try { h.postMessage({ type: 'media', state, kind, title, artist, art, ct, dur, rate, top: window === window.top }); } catch (_) {}
        }, 150);
      };
      for (const e of ['play', 'playing', 'pause', 'ended', 'emptied', 'volumechange', 'seeked', 'ratechange', 'durationchange'])
        document.addEventListener(e, report, true);

      // Typing in a form or editor marks the tab so it isn't put to sleep (and the typing lost).
      let dirty = false;
      const mark = (d) => { if (d === dirty) return; dirty = d; try { h.postMessage({ type: 'formDirty', dirty: d }); } catch (_) {} };
      document.addEventListener('input', (e) => {
        const t = e.target;
        if (!e.isTrusted || !t) return;
        if (t.isContentEditable || t.tagName === 'TEXTAREA' || (t.tagName === 'INPUT' && !/^(checkbox|radio|range|color|file|submit|button|search|password)$/i.test(t.type || ''))) mark(true);
      }, true);
      document.addEventListener('submit', () => mark(false), true);
    })();
    """

    static let togglePlayback = """
    (() => {
      const els = [...document.querySelectorAll('video, audio')];
      const playing = els.filter(m => !m.paused && !m.ended);
      if (playing.length) { playing.forEach(m => m.pause()); return 'paused'; }
      const last = els.find(m => m.currentTime > 0 && !m.ended) || els[0];
      if (last) { last.play(); return 'playing'; }
      return 'none';
    })();
    """

    /// Skips the playing (or last paused) media by `seconds`; 'seeked' then reports the new position.
    static func seek(by seconds: Double) -> String {
        """
        (() => {
          const els = [...document.querySelectorAll('video, audio')];
          const m = els.find(m => !m.paused && !m.ended) || els.find(m => m.currentTime > 0 && !m.ended);
          if (m) m.currentTime = Math.max(0, Math.min(isFinite(m.duration) ? m.duration : Infinity, m.currentTime + \(seconds)));
        })();
        """
    }

    /// Leaving a tab: float a playing, audible video. Skips calls (camera streams),
    /// muted background loops, and videos already floating.
    static let autoPictureInPicture = """
    (() => {
      const v = [...document.querySelectorAll('video')].find(v => !v.paused && !v.muted && !v.srcObject && v.videoWidth > 0 && v.readyState > 2);
      if (!v || v.webkitPresentationMode !== 'inline' || !v.webkitSupportsPresentationMode?.('picture-in-picture')) return false;
      v.webkitSetPresentationMode('picture-in-picture');
      return true;
    })();
    """

    static let pictureInPicture = """
    (() => {
      const v = [...document.querySelectorAll('video')].find(v => !v.paused) || document.querySelector('video');
      if (!v) return false;
      if (v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture')) {
        v.webkitSetPresentationMode(v.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture');
        return true;
      }
      return false;
    })();
    """
}

/// Without Apple's browser-passkey entitlement, macOS rejects every WebAuthn
/// request from the app (ASAuthorizationError 1004). Sites like Google then hang
/// or show a vague error. This page-world shim makes the browser honestly report
/// "no passkeys", so sites skip straight to password / "Try another way", and
/// reports explicit (non-conditional) attempts so the app can explain.
enum PasskeyShim {
    static let source = """
    (() => {
      if (!window.PublicKeyCredential || !navigator.credentials) return;
      const P = window.PublicKeyCredential;
      const no = () => Promise.resolve(false);
      try { P.isUserVerifyingPlatformAuthenticatorAvailable = no; } catch (_) {}
      try { if (P.isConditionalMediationAvailable) P.isConditionalMediationAvailable = no; } catch (_) {}
      try {
        if (P.getClientCapabilities) P.getClientCapabilities = () => Promise.resolve({
          conditionalCreate: false, conditionalGet: false, hybridTransport: false,
          passkeyPlatformAuthenticator: false, userVerifyingPlatformAuthenticator: false });
      } catch (_) {}
      const tell = (op) => {
        try { window.webkit.messageHandlers.vanePasskey.postMessage({ type: 'passkeyBlocked', op, host: location.hostname }); } catch (_) {}
      };
      for (const op of ['get', 'create']) {
        const orig = navigator.credentials[op] && navigator.credentials[op].bind(navigator.credentials);
        if (!orig) continue;
        navigator.credentials[op] = function (options) {
          if (options && options.publicKey) {
            // Conditional (autofill) requests are silent background probes: just decline.
            if (options.mediation !== 'conditional') tell(op);
            return Promise.reject(new DOMException('Passkeys are not available in this browser yet.', 'NotAllowedError'));
          }
          return orig(options);
        };
      }
    })();
    """
}

/// Per-site fixes for sites that misbehave with Vane's Safari-style user agent.
/// Empty for now. Google Docs used to need one, but with the current Safari
/// version in the default user agent it is supported and renders sharply.
/// (Version/26 renders its canvas at quarter resolution; dropping the Version
/// token shows an "unsupported browser" banner.)
enum SiteQuirks {
    static let userAgents: [String: String] = [:]

    static func userAgent(for host: String?) -> String? {
        host.flatMap { userAgents[$0] }
    }
}
