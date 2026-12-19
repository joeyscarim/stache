import Foundation
import StacheKit

// The `stache` command. Run `stache help` for what it can do.
// Everything is read-only except `stache maintenance run`, which asks first.

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()
let pages = Cleaners.all().map(\.id)

let status: Int32
switch command {
case "help", "-h", "--help":
    status = Help.run(arguments)
case _ where arguments.contains("-h") || arguments.contains("--help"):
    // `stache maintenance run --help`, `stache scan -h`…
    status = Help.run([pages.contains(command) && command != "maintenance" ? "scan" : command])
case "storage":
    status = StorageCommand.run(arguments)
case "overview":
    status = await OverviewCommand.run(arguments)
case "updates":
    status = await UpdatesCommand.run(arguments)
case "scan":
    status = await ScanCommand.run(arguments)
case "maintenance" where arguments.first == "run":
    status = await MaintenanceCommand.run(Array(arguments.dropFirst()))
case _ where pages.contains(command):
    // `stache xcode` is short for `stache scan xcode`.
    status = await ScanCommand.run([command] + arguments)
default:
    printError("Unknown command “\(command)”. Run `stache help` to see what stache can do.")
    status = 64
}
exit(status)
