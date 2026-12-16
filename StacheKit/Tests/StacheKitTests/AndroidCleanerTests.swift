import Foundation
import Testing
@testable import StacheKit

@Suite struct AndroidCleanerTests {
    private func scan(_ cleaner: AndroidCleaner) async -> [CleanableItem] {
        var items: [CleanableItem] = []
        for await event in cleaner.scan() {
            if case .item(let item) = event { items.append(item) }
        }
        return items
    }

    private func cleaner(_ folder: TestFolder, running: AndroidProcesses = AndroidProcesses()) -> AndroidCleaner {
        AndroidCleaner(home: folder.url, environment: [:], processes: { running })
    }

    private let image = "system-images/android-37.0/google_apis_playstore/arm64-v8a"

    private func writeEmulator(_ folder: TestFolder, name: String, image: String, started: Bool = true) throws {
        try folder.text(".android/avd/\(name).ini", "path=\(folder.url.path)/.android/avd/\(name).avd\ntarget=android-37.0\n")
        try folder.text(".android/avd/\(name).avd/config.ini", """
            avd.ini.displayname=\(name.replacingOccurrences(of: "_", with: " "))
            image.sysdir.1=\(image)/
            tag.display=Google Play
            tag.id=google_apis_playstore
            target=android-37.0
            """)
        try folder.file(".android/avd/\(name).avd/userdata-qemu.img", bytes: 4096)
        if started { try folder.text(".android/avd/\(name).avd/hardware-qemu.ini", "hw.cpu.ncore=4") }
    }

    private func writeImage(_ folder: TestFolder, _ path: String, tag: String) throws {
        try folder.text("Library/Android/sdk/\(path)/source.properties", "SystemImage.TagDisplay=\(tag)\n")
        try folder.file("Library/Android/sdk/\(path)/system.img", bytes: 4096)
    }

    @Test func emulatorsAndTheImagesTheyUse() async throws {
        let folder = try TestFolder()
        try writeImage(folder, image, tag: "Google Play")
        try writeImage(folder, "system-images/android-35/google_apis/arm64-v8a", tag: "Google APIs")
        try writeEmulator(folder, name: "Pixel_9", image: image)
        try writeEmulator(folder, name: "Old_Phone", image: "system-images/android-30/default/x86_64", started: false)

        let items = await scan(cleaner(folder, running: AndroidProcesses(emulators: ["Pixel_9"])))

        let pixel = try #require(items.first { $0.title == "Pixel 9" })
        #expect(pixel.subtitle == "Android 17 · Google Play")
        #expect(pixel.disabledReason != nil, "A running emulator can't be selected")
        guard case .files(let urls) = pixel.action else { Issue.record("Expected files"); return }
        #expect(Set(urls.map(\.lastPathComponent)) == ["Pixel_9.avd", "Pixel_9.ini"])

        let old = try #require(items.first { $0.title == "Old Phone" })
        #expect(old.isSelectable)
        #expect(old.badges.map(\.text) == ["System image missing", "Never started"])

        let images = items.filter { $0.categoryID == AndroidCleaner.Category.systemImages }
        let used = try #require(images.first { $0.title == "Android 17 · Google Play" })
        #expect(used.subtitle == "API 37.0 · arm64-v8a")
        #expect(used.badges.map(\.text) == ["1 emulator"])
        let unused = try #require(images.first { $0.title == "Android 15 · Google APIs" })
        #expect(unused.badges.map(\.text) == ["No emulators"])
    }

    @Test func newestSDKPackageIsMarked() async throws {
        let folder = try TestFolder()
        for version in ["35.0.0", "36.0.0", "9.0.0"] {
            try folder.file("Library/Android/sdk/build-tools/\(version)/aapt", bytes: 1024)
        }
        try folder.file("Library/Android/sdk/platforms/android-36.1/android.jar", bytes: 1024)
        try folder.file("Library/Android/sdk/ndk/27.1.12297006/ndk-build", bytes: 1024)

        let items = await scan(cleaner(folder)).filter { $0.categoryID == AndroidCleaner.Category.sdkPackages }
        let newest = items.filter { $0.badges.map(\.text).contains("Newest") }.map(\.title)
        #expect(newest == ["Build Tools 36.0.0"], "Only kinds with more than one version get a badge")
        #expect(Set(items.filter(\.isOlderVersion).map(\.title)) == ["Build Tools 35.0.0", "Build Tools 9.0.0"])
        #expect(items.contains { $0.title == "Android 16 SDK Platform" && $0.subtitle?.hasPrefix("API 36.1") == true })
        #expect(items.contains { $0.title == "NDK 27.1.12297006" })
    }

    @Test func gradleCachesAndRunningDaemons() async throws {
        let folder = try TestFolder()
        try folder.file(".gradle/caches/modules-2/files-2.1/lib.jar", bytes: 1024)
        try folder.file(".gradle/caches/9.3.1/kotlin-dsl/x", bytes: 1024)
        try folder.file(".gradle/caches/journal-1/journal.bin", bytes: 1024)
        try folder.file(".gradle/wrapper/dists/gradle-9.3.1-bin/abc/gradle.zip", bytes: 1024)
        try folder.file(".gradle/wrapper/dists/gradle-9.4.1-all/abc/gradle.zip", bytes: 1024)
        try folder.file(".gradle/daemon/9.4.1/daemon-123.out.log", bytes: 1024)
        try folder.file(".gradle/daemon/9.4.1/registry.bin", bytes: 1024)
        try folder.file(".gradle/jdks/OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.13_11.tar.gz", bytes: 1024)
        try folder.file(".gradle/jdks/OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.13_11.tar.gz.lock", bytes: 17)
        try folder.file(".gradle/jdks/eclipse_adoptium-17-aarch64-os_x.2.reserved.lock", bytes: 17)
        try folder.file(".gradle/jdks/CACHEDIR.TAG", bytes: 17)

        let items = await scan(cleaner(folder, running: AndroidProcesses(gradleDaemons: true)))
        #expect(Set(items.map(\.title)) == [
            "Downloaded dependencies", "Gradle 9.3.1 caches", "Gradle 9.3.1", "Gradle 9.4.1", "Gradle daemon logs",
            "Downloaded JDK archive",
        ])
        #expect(items.first { $0.title == "Gradle 9.3.1" }?.isOlderVersion == true)
        let jdk = try #require(items.first { $0.title == "Downloaded JDK archive" })
        guard case .files(let jdkFiles) = jdk.action else { Issue.record("Expected files"); return }
        #expect(Set(jdkFiles.map(\.lastPathComponent)) == [
            "OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.13_11.tar.gz", "OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.13_11.tar.gz.lock",
        ], "Locks for unpacked JDKs and the cache tag are kept")
        #expect(items.allSatisfy { $0.badges.map(\.text).contains("Gradle running") })
        #expect(items.first { $0.title == "Gradle 9.4.1" }?.badges.map(\.text).contains("Newest") == true)

        let logs = try #require(items.first { $0.title == "Gradle daemon logs" })
        guard case .files(let urls) = logs.action else { Issue.record("Expected files"); return }
        #expect(urls.map(\.lastPathComponent) == ["daemon-123.out.log"], "The daemon registry is kept")
    }

    @Test func olderStudioVersionsAreListedWholeAndTheCurrentOneKeepsLocalHistory() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Caches/Google/AndroidStudio2026.2.2/caches/c", bytes: 1024)
        try folder.file("Library/Caches/Google/AndroidStudio2026.2.2/index/i", bytes: 1024)
        try folder.file("Library/Caches/Google/AndroidStudio2026.2.2/LocalHistory/h", bytes: 1024)
        try folder.file("Library/Caches/Google/AndroidStudio2026.1.1/caches/c", bytes: 1024)
        try folder.file("Library/Application Support/Google/AndroidStudio2026.1.1/options/o.xml", bytes: 1024)
        try folder.file("Library/Application Support/Google/AndroidStudio2026.2.2/options/o.xml", bytes: 1024)
        try folder.file("Library/Application Support/Google/AndroidStudioPreview2026.3/options/o.xml", bytes: 1024)
        try folder.file("Library/Application Support/Google/Chrome/Default/Cookies", bytes: 1024)

        let items = await scan(cleaner(folder))
        #expect(Set(items.map(\.title)) == ["Android Studio 2026.2.2 caches", "Android Studio 2026.1.1"],
                "The current version's settings, the Preview channel's newest and other Google apps aren't listed")

        let current = try #require(items.first { $0.title == "Android Studio 2026.2.2 caches" })
        guard case .files(let currentURLs) = current.action else { Issue.record("Expected files"); return }
        #expect(Set(currentURLs.map(\.lastPathComponent)) == ["caches", "index"])

        let old = try #require(items.first { $0.title == "Android Studio 2026.1.1" })
        #expect(old.badges.map(\.text) == ["Old version"])
        guard case .files(let oldURLs) = old.action else { Issue.record("Expected files"); return }
        #expect(oldURLs.count == 2 && oldURLs.allSatisfy { $0.lastPathComponent == "AndroidStudio2026.1.1" })
    }

    @Test func environmentOverridesLocations() {
        let cleaner = AndroidCleaner(home: URL(fileURLWithPath: "/Users/me"),
                                     environment: ["ANDROID_HOME": "/opt/android", "GRADLE_USER_HOME": "/opt/gradle"],
                                     processes: { AndroidProcesses() })
        #expect(cleaner.sdk.path == "/opt/android")
        #expect(cleaner.gradleHome.path == "/opt/gradle")
        #expect(cleaner.avdHome.path == "/Users/me/.android/avd")
    }

    @Test func runningProcessesAreParsed() {
        let ps = """
        /Users/me/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -netdelay none -avd Pixel_9 -qt-hide-window
        /Users/me/Library/Android/sdk/emulator/emulator @Small_Phone -no-window
        /usr/bin/java -cp gradle-daemon.jar org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.4.1
        /usr/bin/vim notes-avd-@x.txt -avd Fake
        """
        let parsed = AndroidProcesses.parse(ps)
        #expect(parsed.emulators == ["Pixel_9", "Small_Phone"])
        #expect(parsed.gradleDaemons)
    }

    @Test func androidVersionNames() {
        #expect(AndroidVersion("android-36").name == "Android 16")
        #expect(AndroidVersion("android-36").api == "API 36")
        #expect(AndroidVersion("android-36.1").api == "API 36.1")
        #expect(AndroidVersion("android-99").name == "Android API 99")
        #expect(AndroidVersion("android-Baklava").name == "Android Baklava Preview")
        #expect(AndroidVersion("android-Baklava").api == nil)
    }

    @Test func everyFileItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        try writeImage(folder, image, tag: "Google Play")
        try writeEmulator(folder, name: "Pixel_9", image: image)
        try folder.file("Library/Android/sdk/build-tools/36.0.0/aapt", bytes: 100)
        try folder.file("Library/Android/sdk/ndk-bundle/x", bytes: 100)
        try folder.file("Library/Android/sdk/.temp/x", bytes: 100)
        try folder.file(".android/cache/x", bytes: 100)
        try folder.file(".gradle/caches/modules-2/x", bytes: 100)
        try folder.file(".gradle/jdks/jdk-21/x", bytes: 100)
        try folder.file(".gradle/native/x", bytes: 100)
        try folder.file(".gradle/kotlin-profile/x", bytes: 100)
        try folder.file(".konan/kotlin-native-prebuilt-macos-aarch64-2.1.0/x", bytes: 100)
        try folder.file("Library/Caches/Google/AndroidStudio2026.2.2/index/x", bytes: 100)
        try folder.file("Library/Logs/Google/AndroidStudio2026.2.2/idea.log", bytes: 100)
        try folder.file("Library/Application Support/Google/AndroidStudio2026.1.1/x", bytes: 100)

        let cleaner = cleaner(folder)
        let guardrail = PathGuard(allowedRoots: cleaner.allowedRoots)
        let items = await scan(cleaner)
        #expect(items.count == 14)
        for item in items {
            guard case .files(let urls) = item.action else { Issue.record("Expected files for \(item.title)"); continue }
            for url in urls { #expect(guardrail.isAllowed(url), "\(url.path)") }
        }
    }
}

private extension TestFolder {
    func text(_ path: String, _ contents: String) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file, atomically: true, encoding: .utf8)
    }
}
