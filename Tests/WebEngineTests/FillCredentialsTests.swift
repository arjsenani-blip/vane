import BrowserCore
import Foundation
import Testing
import WebKit
@testable import WebEngine

@MainActor @Suite struct FillCredentialsTests {
    @Test func fillsTheFormOnlyOnTheSiteItWasUnlockedFor() async throws {
        let tab = WebTab(id: TabID(), context: ProfileContext(profile: Profile(name: "Fill"), ephemeral: true, policy: nil, settings: PrivacySettings()))
        let view = tab.wake(url: nil, interactionState: nil)
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        view.loadHTMLString("<form><input name=email type=email><input id=p type=password autocomplete=current-password></form>",
                            baseURL: URL(string: "https://login.example.com/"))
        let read = "document.readyState + '|' + (document.querySelector('#p')?.value ?? 'none')"
        for _ in 0..<100 where (try? await view.evaluateJavaScript(read)) as? String != "complete|" { try await Task.sleep(for: .milliseconds(50)) }

        #expect(await tab.fillCredentials(username: "ana@example.com", password: "p\"w\\1", onlyOn: "other.com") == false)
        #expect(try await view.evaluateJavaScript(read) as? String == "complete|")
        #expect(await tab.fillCredentials(username: "ana@example.com", password: "p\"w\\1", onlyOn: "login.example.com"))
        #expect(try await view.evaluateJavaScript(read) as? String == "complete|p\"w\\1")
        #expect(try await view.evaluateJavaScript("document.querySelector('[name=email]').value") as? String == "ana@example.com")
    }
}
