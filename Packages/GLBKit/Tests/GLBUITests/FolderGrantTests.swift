import Foundation
import Testing
@testable import GLBUI

@Suite struct FolderGrantTests {
    let file = URL(fileURLWithPath: "/Users/me/Models/Fox/fox.gltf")

    @Test(arguments: ["/Users/me/Models/Fox", "/Users/me/Models/Fox/", "/Users/me/Models", "/Users/me/Models/./Fox", "/"])
    func folderHoldingTheFileOrAboveItContainsIt(folder: String) {
        #expect(FolderGrant.folder(URL(fileURLWithPath: folder), contains: file))
    }

    @Test(arguments: ["/Users/me/Models/Fox/textures", "/Users/me/Models/Fo", "/Users/me/Other", "/Users/me/Models/Fox2"])
    func otherFoldersDoNotContainIt(folder: String) {
        #expect(!FolderGrant.folder(URL(fileURLWithPath: folder), contains: file))
    }
}
