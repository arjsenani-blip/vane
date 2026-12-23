import Testing
@testable import WebEngine

@Suite struct StorageAccessTests {
    @Test func googleSandboxFramesCountAsGoogle() {
        #expect(StorageAccess.sameOrganization("abc123.scf.usercontent.goog", "google.com"))
        #expect(StorageAccess.sameOrganization("googleusercontent.com", "google.com"))
        #expect(!StorageAccess.sameOrganization("evil-usercontent.goog", "google.com"))
        #expect(!StorageAccess.sameOrganization("example.com", "google.com"))
    }
}
