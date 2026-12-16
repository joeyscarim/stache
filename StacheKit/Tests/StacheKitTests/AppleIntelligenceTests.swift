import Foundation
import Testing
@testable import StacheKit

@Suite struct AppleIntelligenceTests {
    @Test func inventoryCountsOnlyAssetsOnDisk() {
        let info: [String: Any] = ["SystemAssets": [
            ["isPresentOnDevice": true, "metadata": [
                "AssetType": "com.apple.MobileAsset.UAF.FM.GenerativeModels",
                "com.apple.UnifiedAssetFramework.UnarchivedSize": 5_000]],
            ["isPresentOnDevice": true, "metadata": [
                "AssetType": "com.apple.MobileAsset.UAF.FM.GenerativeModels", "_UnarchivedSize": "2000"]],
            ["isPresentOnDevice": false, "metadata": [
                "AssetType": "com.apple.MobileAsset.UAF.FM.Visual",
                "com.apple.UnifiedAssetFramework.UnarchivedSize": 9_000]],
            ["isPresentOnDevice": true],
        ]]
        #expect(AppleIntelligence.parseInventory(info) == [
            .init(type: "com.apple.MobileAsset.UAF.FM.GenerativeModels", specifier: "", bytes: 5_000),
            .init(type: "com.apple.MobileAsset.UAF.FM.GenerativeModels", specifier: "", bytes: 2_000),
        ])
    }

    private func asset(_ type: String, _ bytes: Int64, _ specifier: String = "") -> AppleIntelligence.Asset {
        .init(type: "com.apple.MobileAsset.UAF." + type, specifier: specifier, bytes: bytes)
    }

    @Test func modelsAreGroupedByWhatUsesThem() {
        let groups = AppleIntelligence.groups(from: [
            asset("FM.CodeLM", 7_000),
            asset("FM.GenerativeModels", 6_000),
            asset("FM.Overrides", 500),
            asset("Siri.Understanding", 800),
            asset("IF.Planner", 400),
            asset("Photos.SpatialPhotosRelive", 300),
            asset("DeviceCheck", 20),
            asset("Translation.Assets", 0),
        ])
        #expect(groups.map(\.title) == ["Xcode code completion", "Foundation models", "Siri", "Photos", "Other"])
        #expect(groups.map(\.bytes) == [7_000, 6_500, 1_200, 300, 20])
        #expect(groups.flatMap(\.versions).isEmpty)
    }

    @Test func olderVersionsOfAModelAreFlagged() throws {
        let mb: Int64 = 1_000_000
        let code = "com.apple.fm.code.generate_small"
        let prompts = "com.apple.gm.server.instruct_server_v1.photos_memories_global_traits"
        let groups = AppleIntelligence.groups(from: [
            asset("FM.CodeLM", 2_210 * mb, code + "_v1.base"),
            asset("FM.CodeLM", 2 * mb, code + "_v1.tokenizer"),
            asset("FM.CodeLM", 2_480 * mb, code + "_v2.base"),
            asset("FM.CodeLM", 2_490 * mb, code + "_v3.base"),
            asset("FM.CodeLM", 3 * mb, code + "_v3.tokenizer"),
            asset("FM.CodeLM", 246 * mb, "com.apple.fm.code.generate_safety_guardrail.base"),
            asset("FM.GenerativeModels", 7_000 * mb, "com.apple.fm.language.instruct_v1.base"),
            // Small numbered prompt files that macOS uses side by side aren't versions.
            asset("FM.GenerativeModels", 16_000, prompts + "_v2.generic"),
            asset("FM.GenerativeModels", 25_000, prompts + "_v3.generic"),
        ])
        let xcode = try #require(groups.first { $0.title == "Xcode code completion" })
        #expect(xcode.versions.map(\.number) == [3, 2, 1])
        #expect(xcode.versions.map(\.bytes) == [2_493 * mb, 2_480 * mb, 2_212 * mb])
        #expect(xcode.versions.map(\.isNewest) == [true, false, false])
        #expect(xcode.olderVersionBytes == 4_692 * mb)
        #expect(xcode.sharedBytes == 246 * mb)
        // One version alone isn't listed, and neither are the prompt files.
        #expect(groups.first { $0.title == "Foundation models" }?.versions.isEmpty == true)
    }

    @Test func featureFlagOverridesAreReadAndWritten() throws {
        let folder = try TestFolder()
        let flag = AppleIntelligence.flags[0]
        #expect(flag.domain == "IntelligenceFlow" && flag.key == "Campo")
        #expect(!flag.isTurnedOff(in: folder.url))

        try folder.plist("IntelligenceFlow.plist", ["Campo": ["Enabled": false], "Other": ["Enabled": true]])
        #expect(flag.isTurnedOff(in: folder.url))
        try folder.plist("IntelligenceFlow.plist", ["Campo": ["Enabled": true]])
        #expect(!flag.isTurnedOff(in: folder.url))

        let off = flag.command(turnOff: true, folder: URL(fileURLWithPath: "/Library/Preferences/FeatureFlags/Domain"))
        #expect(off == "/bin/mkdir -p /Library/Preferences/FeatureFlags/Domain && /usr/bin/defaults write /Library/Preferences/FeatureFlags/Domain/IntelligenceFlow Campo -dict Enabled -bool false && /bin/chmod 644 /Library/Preferences/FeatureFlags/Domain/IntelligenceFlow.plist")
        #expect(flag.command(turnOff: false) == "/usr/bin/defaults delete /Library/Preferences/FeatureFlags/Domain/IntelligenceFlow Campo")
    }

    @Test func flagsExistOnlyWhereMacOSListsThem() throws {
        let folder = try TestFolder()
        try folder.plist("WritingTools.plist", ["LightweightUI_macOS": ["DevelopmentPhase": "FeatureComplete"]])
        #expect(AppleIntelligence.flags[1].exists(in: folder.url))
        #expect(!AppleIntelligence.flags[0].exists(in: folder.url))
    }

    @Test func administratorCommandsBecomeOneAppleScriptLine() {
        let arguments = Shell.administratorArguments("/usr/bin/true", prompt: "Stache wants to test.")
        #expect(arguments == ["-e", "do shell script \"/usr/bin/true\" with prompt \"Stache wants to test.\" with administrator privileges"])
    }
}
