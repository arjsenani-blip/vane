import Testing
@testable import Credentials

@Test func strongPasswordsMeetCommonSiteRules() {
    var seen = Set<String>()
    for _ in 0..<500 {
        let p = PasswordGenerator.strong()
        #expect(p.count == 20)
        #expect(p.filter { $0 == "-" }.count == 2)
        #expect(p.contains { $0.isUppercase })
        #expect(p.contains { $0.isNumber })
        #expect(p.contains { $0.isLowercase })
        seen.insert(p)
    }
    #expect(seen.count == 500)
}
