import AppKit
import Sources

let arguments = CommandLine.arguments

func folder(after flag: String) -> URL? { arguments.value(after: flag).map { URL(filePath: $0, directoryHint: .isDirectory) } }

if let pictures = folder(after: "--snapshot"), let library = folder(after: "--library") {
    let application = NSApplication.shared
    // No icon in the Dock, no window on the screen and no focus taken.
    application.setActivationPolicy(.prohibited)
    Task {
        do {
            for file in try await Snapshot.all(of: library, into: pictures) { print(file.path) }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("The pictures were not made. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    application.run()
} else if let options = Measure.Options(arguments) {
    guard let folder = options.inside else { exit(MeasureRun.run(options, arguments: arguments)) }
    do {
        let measure = try Measure(options, inside: folder)
        // A window that nobody sees, unless they ask for it.
        let application = NSApplication.shared
        application.setActivationPolicy(options.isVisible ? .regular : .prohibited)
        measure.start(in: application)
        application.run()
    } catch {
        MeasureRun.say(error)
        exit(1)
    }
} else {
    let session = Session(remembered: Remembered(.standard), settingsFile: SettingsFile.usual, features: features, openPapers: OpenPapers())
    // Before anything else, as it takes longest.
    session.readEarly()
    let application = NSApplication.shared
    application.delegate = session
    application.setActivationPolicy(.regular)
    // The application itself does not hold on to its delegate.
    withExtendedLifetime(session) { application.run() }
}
