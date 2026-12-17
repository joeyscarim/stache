import Foundation
import StacheKit

/// `stache storage`: the disk's used, purgeable and free space, right away. Like the top of
/// `stache overview`, without scanning for what's cleanable.
enum StorageCommand {
    static func run(_ arguments: [String]) -> Int32 {
        if let extra = arguments.first {
            printError("`storage` takes no arguments (got “\(extra)”).")
            return 64
        }
        guard let space = DiskSpace.current() else {
            printError("Couldn't read the disk's size.")
            return 1
        }
        OverviewCommand.printStorage(space, cleanable: nil)
        out("\n" + Style.dim("To see what's cleanable: stache overview"))
        return 0
    }
}
