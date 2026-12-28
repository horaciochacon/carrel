import Foundation

/// Why the library refused to do something. Whenever one of these is thrown, no file that the
/// user can edit has been replaced by something they did not write.
public enum LibraryError: Error, Equatable {
    /// The DOI is in the library, under this key.
    case alreadyHere(String)
    case keyTaken(String)
    case invalidKey(String)
    case unknownPaper(String)
    case unknownPart(String)
    case unknownHighlight(String)
    /// The app does not write to a file it cannot read.
    case unreadable(file: String, why: String)
    case notAFile(String)
    case notWritable(String)
    /// The paper's note is not where it was, so writing would begin a second one.
    case noteNotThere(file: String, NotePlace)
    /// Another program kept changing the file.
    case busy(String)
    /// Another program put a file where the app was replacing a PDF. The PDF that was there is `kept`.
    case changedOutside(file: String, kept: String)
    /// The paper's folder became read-only while the app was replacing a PDF, so the one that was
    /// there could not go back to its name. It is `kept`.
    case notPutBack(file: String, kept: String)
    /// The library's own folder is missing or closed to the app.
    case unreachable(String)
    /// The Mac, or the folder's own permissions, keep the app out of it.
    case notAllowed(String)
    /// Another library has taken the place of this one.
    case closed
}

extension LibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .alreadyHere(let key): "This paper is already in the library, as \(key)."
        case .keyTaken(let key): "The name \(key) is already taken."
        case .invalidKey(let key):
            "“\(key)” cannot be a citation key. Use letters without accents, digits, and - _ . + between them."
        case .unknownPaper(let key): "There is no paper \(key) in the library."
        case .unknownPart(let part): "This paper has no PDF “\(part)”."
        case .unknownHighlight: "This highlight is no longer in the library."
        case .unreadable(let file, let why): "\(file) was left as it is: \(why)"
        case .notAFile(let name): "\(name) is not a file that can be copied."
        case .notWritable(let file): "\(file) is locked or read-only."
        case .noteNotThere(let file, let place): place.problem(with: file) ?? "The note \(file) is being replaced. Try again in a moment."
        case .busy(let file): "Another program keeps changing \(file). Try again in a moment."
        case .changedOutside(let file, let kept):
            "Another program changed \(file) while it was being replaced. The earlier PDF is in the paper's folder as “\(kept)”."
        case .notPutBack(let file, let kept):
            "The paper's folder became read-only while \(file) was being replaced. The earlier PDF is in it as “\(kept)”."
        case .unreachable(let folder): "The library folder \(folder) cannot be opened."
        case .notAllowed(let folder):
            "Carrel may not open the folder \(folder). Allow it in System Settings, under Privacy & Security > Files and Folders. "
                + "If Carrel is allowed there, look at the folder's own permissions in Finder."
        case .closed: "This library is not open any more."
        }
    }
}

extension LibraryError {
    /// What stands in the way of a folder that could not be read or made.
    public static func reaching(_ folder: URL, _ error: any Error) -> LibraryError {
        [EPERM, EACCES].contains(SafeFile.posixCode(of: error)) ? .notAllowed(folder.path) : .unreachable(folder.path)
    }
}

extension NotePlace {
    /// - Parameter file: the name the note should have.
    /// - Returns: what the user should know, in words that say what helps.
    func problem(with file: String) -> String? {
        switch self {
        case .there, .away: nil
        case .missing:
            "The note \(file) is gone from the paper's folder. Put it back, or start a new one with the thoughts shown here."
        case .elsewhere(let names) where names.count == 1:
            "The note \(file) is now called “\(names[0])”. Until it has its name back, nothing is written to it."
        case .elsewhere(let names):
            "The note \(file) is gone, and more than one file has its thoughts: \(names.joined(separator: ", ")). "
                + "Give the right one the name \(file)."
        }
    }
}

/// What became of a thought that was saved.
public enum ThoughtSave: Equatable, Sendable {
    case saved
    /// It was also changed outside the app. This is what the note now holds, and what the next
    /// save has to give as `was`.
    case keptBoth(String)
}
