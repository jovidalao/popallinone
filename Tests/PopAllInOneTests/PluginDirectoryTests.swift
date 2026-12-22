import CryptoKit
import XCTest
@testable import PopAllInOneCore

final class PluginDirectoryTests: XCTestCase {
    private let source = """
    paio 1
    id: demo-search
    name: Demo Search
    description: Search the selection
    author: Test
    version: 1.0.0

    --- open
    https://example.com/?q={text}
    """

    func testDownloadURLAcceptsOnlyPlainIDs() {
        XCTAssertEqual(
            PluginDirectory.downloadURL(id: "demo-search")?.absoluteString,
            "https://popallin.one/plugins/demo-search.paio"
        )
        for bad in ["", "ab", "Demo", "../secret", "a/b/c", "https://evil.example/x", "demo search", "demo%2Fx", "demo\n-x"] {
            XCTAssertNil(PluginDirectory.downloadURL(id: bad), bad)
        }
    }

    func testRejectsAnythingWithoutTheOfficialSignature() throws {
        let unsigned = Data(source.utf8)
        XCTAssertThrowsError(try PluginDirectory.validate(unsigned, status: 200, id: "demo-search")) {
            XCTAssertEqual($0 as? PluginDirectory.InstallError, .notReviewed)
        }
        // Signed by someone else's key: rejected while parsing.
        let forged = try PluginSignature.sign(source, privateKey: Curve25519.Signing.PrivateKey())
        XCTAssertThrowsError(try PluginDirectory.validate(Data(forged.utf8), status: 200, id: "demo-search")) {
            XCTAssertEqual($0 as? PluginPackageError, .badSignature)
        }
        for (status, expected) in [(404, PluginDirectory.InstallError.notFound), (410, .notFound), (502, .unavailable)] {
            XCTAssertThrowsError(try PluginDirectory.validate(unsigned, status: status, id: "demo-search")) {
                XCTAssertEqual($0 as? PluginDirectory.InstallError, expected)
            }
        }
    }

    func testOfficialKeysAreValid() throws {
        XCTAssertFalse(PluginSignature.officialPublicKeys.isEmpty)
        for key in PluginSignature.officialPublicKeys {
            XCTAssertNoThrow(try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(Data(base64Encoded: key))))
        }
    }
}
