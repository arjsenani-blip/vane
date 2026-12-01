import { LayoutGrid, History, KeyRound, Cookie, Puzzle, Sun, Bookmark, Check } from 'lucide-react'
import { Bar, Button, Stage, Window, type Act } from '../../kit'
import './import.css'

// Vane "Import from Arc" sheet, design check for the AppKit dialog.
// One still: a Vane window (Personal space gradient) with the sheet down from
// its title bar. Arc first, one row per kind of data with what was found;
// other browsers' bookmarks below; the Keychain note sits next to the rows it
// explains, not under the buttons.

type S = Record<string, never>
const initial: S = {}
async function script(a: Act<S>) { await a.wait(4000) }

const ARC: [typeof LayoutGrid, string, string, boolean][] = [
  [LayoutGrid, 'Spaces & pinned tabs', '4 spaces · 63 tabs', true],
  [Sun, 'Today tabs', '18 tabs', true],
  [History, 'History', 'Last 100,000 pages', true],
  [KeyRound, 'Passwords', 'Saved to Vane’s Keychain', true],
  [Cookie, 'Cookies', 'Stay signed in to sites', true],
  [Puzzle, 'Extensions', '5 from the Chrome Web Store', true],
]

function Box({ on }: { on: boolean }) {
  return <span className="im-box" data-on={on || undefined}>{on && <Check size={10} strokeWidth={3.4} />}</span>
}

export default function VaneImport() {
  return (
    <Stage<S> width={760} height={560} initial={initial} poster={initial} script={script}
      accent="#0e8a7e" greys="cool" ground={['#cfe6e1', '#d6dff2']} className="im-stage">
      {() => (
        <div className="im-scene">
          <Window className="im-window" sidebarWidth={200} sidebarStyle="floating" lightsSize="large"
            sidebar={<div className="im-side">{[120, 96, 140, 84, 110, 100, 128].map((w, i) => <div key={i} className="im-row"><span className="im-fav" /><Bar w={w} h={7} r={3.5} tone={2} /></div>)}</div>}
            body={{ className: 'im-body' }}>
            <div className="im-page"><Bar w={260} h={14} r={7} tone={2} /><Bar w={380} h={8} r={4} tone={1} /><Bar w={340} h={8} r={4} tone={1} /></div>
          </Window>
          <div className="im-sheet">
            <header>
              <h2>Import from Arc</h2>
              <p>Tabs arrive asleep and load when you open them.</p>
            </header>
            <div className="im-group">
              {ARC.map(([I, label, detail, on]) => (
                <div className="im-item" key={label}>
                  <Box on={on} />
                  <span className="im-ic"><I size={13} strokeWidth={2} /></span>
                  <span className="im-label">{label}</span>
                  <span className="im-detail">{detail}</span>
                </div>
              ))}
            </div>
            <p className="im-note"><KeyRound size={11} strokeWidth={2.2} /> macOS will ask before Vane reads Arc’s passwords and cookies.</p>
            <div className="im-item im-item--solo"><Box on /><span className="im-label">Keep each Arc profile’s logins separate</span></div>
            <h4>Other browsers</h4>
            <div className="im-group">
              <div className="im-item"><Box on={false} /><span className="im-ic"><Bookmark size={13} strokeWidth={2} /></span><span className="im-label">Google Chrome bookmarks</span><span className="im-detail">212 bookmarks</span></div>
            </div>
            <footer><Button className="im-btn">Cancel</Button><Button className="im-btn im-btn--go">Import</Button></footer>
          </div>
        </div>
      )}
    </Stage>
  )
}
