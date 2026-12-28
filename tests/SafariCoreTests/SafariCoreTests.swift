import Foundation
import Testing
import SafariCore

@Test func reportsPackageVersion() {
    #expect(version() == 0x000101)
}

@Test func unimplementedCompilerThrowsReadableError() {
    #expect(throws: SafariCoreError.notImplemented("rule compiler is not implemented")) {
        _ = try compileRules(Data("||blocked.example^".utf8))
    }
}
