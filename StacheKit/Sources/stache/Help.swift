import StacheKit

/// `stache help [command]`.
enum Help {
    static func run(_ arguments: [String]) -> Int32 {
        switch arguments.first {
        case nil: out(general)
        case let id? where id != "maintenance" && Cleaners.all().contains(where: { $0.id == id }): out(scan)
        case "overview"?: out(overview)
        case "storage"?: out(storage)
        case "updates"?: out(updates)
        case "scan"?, "projects"?: out(scan)
        case "maintenance"?: out(maintenance)
        case let topic?:
            printError("There's no help for “\(topic)”. Try `stache help`, `stache help maintenance` or `stache help scan`.")
            return 64
        }
        return 0
    }

    static var general: String {
        let cleaners = Cleaners.all().map { "  \(pad($0.id, 17))\($0.title)" }.joined(separator: "\n")
        return """
        \(Style.bold("stache")) finds developer and Mac clutter, and cleans it.

        \(Style.bold("Usage"))
          stache <command> [options]

        \(Style.bold("Commands"))
          storage           Disk space: used, purgeable and free. Instant
          overview          Disk space, what every cleaner found, and the Trash
          scan <cleaner>    List what one cleaner finds. Changes nothing
          updates           Apps and tools with an update waiting
          maintenance run   Clean caches, logs and crash reports, and run upkeep tasks
          help [command]    Show this, or more about one command

        \(Style.bold("Cleaners"))
        \(cleaners)

        \(Style.bold("Examples"))
          stache storage
          stache overview
          stache xcode                      Same as stache scan xcode
          stache projects ~/code            Look for build folders in ~/code, like npkill
          stache updates
          stache maintenance run --dry-run  See what Maintenance would clean
          stache maintenance run --only dns --admin

        Only `maintenance run` changes anything, and it asks first. Run `stache help maintenance` for what it cleans and its options.
        """
    }

    static let overview = """
    \(Style.bold("Usage")): stache overview

    Shows how full your disk is, how much each cleaner found, and the Trash, like the Overview page in the app. Runs every cleaner's scan, which takes a few seconds. Changes nothing.

    The layout fits the terminal's width. Set COLUMNS to change it, like COLUMNS=120 stache overview.
    """

    static let storage = """
    \(Style.bold("Usage")): stache storage

    Shows how full your disk is: used, purgeable (space macOS frees on its own when it needs it) and free, like the top of stache overview. It doesn't scan, so it's instant. Run stache overview to see what's cleanable too.
    """

    static let updates = """
    \(Style.bold("Usage")): stache updates [--beta]

    Lists the apps in /Applications and ~/Applications that update with Sparkle, and which have an update waiting, like the App Updates page in the app. Reads each app's update feed, the same one the app checks, and changes nothing.

    Offers the same releases as each app's own updater. Add --beta to include the betas apps publish for testing too.

    Also asks the App Store for the current version of each app installed from it, like the App Store Updates page.

    And lists the apps and command-line tools brew outdated says Homebrew would upgrade, as of Homebrew's last update. It doesn't run brew update, so run that first for the latest.

    Install updates from the update pages in the app, from each app's own menu, in the App Store app, or with brew upgrade.
    """

    static let scan = """
    \(Style.bold("Usage")): stache scan <cleaner> [folder…]
           stache <cleaner> [folder…]

    Lists everything one cleaner finds, grouped the way its page in the app shows it. Changes nothing. The projects cleaner takes folders to search instead of the ones saved in the app:

      stache projects .
    """

    static var maintenance: String {
        let things = MaintenanceCommand.choices.filter { !$0.isTask }.map(describe).joined(separator: "\n")
        let tasks = MaintenanceCommand.choices.filter(\.isTask).map(describe).joined(separator: "\n")
        return """
        \(Style.bold("Usage")): stache maintenance run [options]
               stache maintenance           List what it finds

        Cleans what the Maintenance page lists. Shows everything it will remove or run, and asks before changing anything.

        \(Style.bold("What to clean")) \(Style.dim("(* by default)"))
        \(things)

        \(Style.bold("Upkeep tasks")) \(Style.dim("(only when you name them)"))
        \(tasks)

        \(Style.bold("Options"))
          --only <list>      Only these, like --only browsers,logs or --only dns
          --include <list>   Add to the defaults, like --include system-caches,trash
          --admin            Include what needs an administrator password, like old system logs, snapshots, dns and spotlight. macOS asks for it
          -n, --dry-run      Show what would happen, and stop
          -y, --yes          Don't ask first
          --trash            Move files to the Trash (the default, unless the app is set to delete)
          --delete           Delete files right away

        \(Style.bold("Examples"))
          stache maintenance run
          stache maintenance run --only browsers --delete
          stache maintenance run --include trash,launch-services --yes
          stache maintenance run --only dns,spotlight --admin
        """
    }

    private static func describe(_ choice: MaintenanceCommand.Choice) -> String {
        let marker = MaintenanceCommand.defaultChoices.contains(choice.name) ? "*" : " "
        return " \(marker)" + pad(choice.name, 17) + choice.summary
    }
}
