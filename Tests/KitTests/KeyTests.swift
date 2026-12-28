import AppKit
import Support
import Testing

@testable import Kit

private func keys(_ text: String) -> [Key] {
    do { return try Key.sequence(text) } catch {
        Issue.record("\(error)")
        return []
    }
}

private func binding(_ mode: Mode, _ text: String, _ command: String, line: Int? = nil) -> KeyBinding {
    KeyBinding(mode: mode, keys: keys(text), command: command, line: line)
}

private let sample = [
    binding(.reader, "gg", "go-start"), binding(.reader, "G", "go-page"), binding(.reader, "gt", "next-tab"),
    binding(.reader, "j", "scroll-down"), binding(.reader, "<C-d>", "half-page"), binding(.any, "<D-k>", "palette"),
    binding(.select, "w", "word"), binding(.select, "0", "line-start"), binding(.select, "2", "green"),
    binding(.select, "j", "line-down"), binding(.any, "j", "any-down"), binding(.any, "<Esc>", "back"),
]

/// Feeds one key after the other and gives each answer.
private func feed(_ engine: inout KeyEngine, _ text: String, _ mode: Mode = .reader) -> [KeyResult] {
    keys(text).map { engine.feed($0, mode: mode) }
}

private func answers(_ text: String, _ mode: Mode = .reader) -> [KeyResult] {
    var engine = KeyEngine(bindings: sample)
    return feed(&engine, text, mode)
}

/// What `config.toml` says about keys, from lines with a mode, keys and a command.
private func file(_ lines: String) -> Configuration {
    let lines = lines.split(separator: "\n", omittingEmptySubsequences: false).map { line in
        let words = line.split(separator: " ").map(String.init)
        return words.count == 3 ? "keys.\(words[0]).\(TOML.quoted(words[1])) = \"\(words[2])\"" : String(line)
    }
    return Configuration(lines.joined(separator: "\n"), settings: [])
}

@MainActor private func problems(_ map: KeyMap) -> [String] { map.problemsWithDefaults + map.problemsInFile.map(\.description) }

// MARK: The engine

@Test func sequencesAndCounts() {
    #expect(answers("g") == [.waiting])
    #expect(answers("gg") == [.waiting, .run("go-start", nil)])
    #expect(answers("12G") == [.waiting, .waiting, .run("go-page", 12)])
    #expect(answers("5j") == [.waiting, .run("scroll-down", 5)])
    #expect(answers("10j") == [.waiting, .waiting, .run("scroll-down", 10)])
    #expect(answers("3gg") == [.waiting, .waiting, .run("go-start", 3)])
    #expect(answers("0", .select) == [.run("line-start", nil)])
    // A count is used once.
    #expect(answers("5jj") == [.waiting, .run("scroll-down", 5), .run("scroll-down", nil)])
}

@Test func digits() {
    #expect(answers("2", .select) == [.run("green", nil)])
    #expect(answers("7w", .select) == [.waiting, .run("word", 7)])
    // Once a count has begun, 0 goes on with it even where 0 is bound.
    #expect(answers("70w", .select) == [.waiting, .waiting, .run("word", 70)])
    #expect(answers("0j") == [.none, .run("scroll-down", nil)])
    // Command-1 is no count.
    #expect(answers("<D-1>j") == [.none, .run("scroll-down", nil)])
}

@Test func hugeCountsStop() {
    let last = answers(String(repeating: "9", count: 60) + "j").last
    #expect(last == .run("scroll-down", KeyEngine.largestCount))
}

@Test func escapeClearsAHalfTypedSequence() {
    #expect(answers("g<Esc>j") == [.waiting, .none, .run("scroll-down", nil)])
    #expect(answers("5<Esc>j") == [.waiting, .none, .run("scroll-down", nil)])
    #expect(answers("<Esc>") == [.run("back", nil)])
    #expect(answers("g<Esc><Esc>") == [.waiting, .none, .run("back", nil)])
}

@Test func aKeyThatDoesNotGoOnStartsAfresh() {
    #expect(answers("gj") == [.waiting, .run("scroll-down", nil)])
    #expect(answers("5gj") == [.waiting, .waiting, .run("scroll-down", nil)])
    #expect(answers("g2j") == [.waiting, .waiting, .run("scroll-down", 2)])
    #expect(answers("gzg") == [.waiting, .none, .waiting])
    #expect(answers("5zj") == [.waiting, .none, .run("scroll-down", nil)])
}

@Test func modesFallBackToAny() {
    for mode in [Mode.reader, .select, .list, .any] { #expect(answers("<D-k>", mode) == [.run("palette", nil)]) }
    #expect(answers("w") == [.none])
    // The mode's own key goes before the one for any mode.
    #expect(answers("j", .select) == [.run("line-down", nil)])
    #expect(answers("j", .list) == [.run("any-down", nil)])
}

@Test func changingModeClearsWhatWasPending() {
    var engine = KeyEngine(bindings: sample)
    #expect(feed(&engine, "5g") == [.waiting, .waiting])
    #expect(engine.isPending)
    #expect(feed(&engine, "j", .select) == [.run("line-down", nil)])
    #expect(feed(&engine, "g") == [.waiting])
    engine.reset()
    #expect(!engine.isPending)
    #expect(feed(&engine, "g") == [.waiting])
}

// MARK: Writing keys

@Test func keysReadAndWrite() throws {
    for text in [
        "gg", "G", "<C-d>", "<D-k>", "<C-A-D-x>", "$", "}", ":", "<CR>", "<Esc>", "<Space>", "<Tab>", "<BS>", "<Up>", "<lt>", "<C-lt>", "é",
    ] {
        #expect(try Key.sequence(text).map(\.description).joined() == text)
    }
    #expect(keys("<c-d>") == [Key("d", .control)])
    // Shift makes no difference to Control, as in Vim, but it does to Command.
    #expect(keys("<C-D>") == keys("<C-d>"))
    #expect(keys("<D-Z>") != keys("<D-z>"))
    #expect(keys("<Return>") == [Key("\r")])
    #expect(keys("<M-x>") == [Key("x", .option)])
    #expect(keys("<") == [Key("<")])
    #expect(keys("<C->>") == [Key(">", .control)])
    for text in ["", "<Foo>", "<C->", "<S-g>", "<C-xy>"] {
        #expect(throws: KeyProblem.self) { try Key.sequence(text) }
    }
}

@Test func keysOfTheSettingsFile() {
    let some = Configuration("[keys.reader]\nJ = 'scroll-down'\nK\n", settings: [])
    #expect(some.keys == [binding(.reader, "J", "scroll-down", line: 2)])
    #expect(some.problems.map(\.line) == [3])

    let many = Configuration(
        "\u{FEFF}# mine\r\n[keys.any]\r\n  '<D-j>'\t= 'palette'  # why\r\n[keys.Writer]\r\nx = 'a'\r\n[keys.list]\r\n'<Foo>' = 'b'\r\nx = 3\r\n'<Esc>' = 'c'\r\n'<Escape>' = 'd'",
        settings: [])
    #expect(
        many.keys == [
            binding(.any, "<D-j>", "palette", line: 3), binding(Mode("writer"), "x", "a", line: 5),
            binding(.list, "<Esc>", "c", line: 9), binding(.list, "<Esc>", "d", line: 10),
        ])
    #expect(many.problems.map(\.line) == [7, 8, 10])
}

// MARK: The table of keys

@MainActor private func command(_ id: String, _ mode: Mode, _ keys: String...) -> Command {
    Command(id: id, title: id, mode: mode, keys: keys) { _, _ in }
}

@MainActor @Test func userKeysReplaceDefaults() {
    let commands = [command("down", .reader, "j", "<Down>"), command("up", .reader, "k"), command("palette", .any, ":")]
    #expect(problems(KeyMap(commands: commands, views: [], user: [])).isEmpty)

    let map = KeyMap(commands: commands, views: [], user: file("reader j up\nreader J down\nlist j down").keys)
    #expect(problems(map).isEmpty)
    var engine = KeyEngine(bindings: map.bindings)
    #expect(feed(&engine, "jJk:") == [.run("up", nil), .run("down", nil), .run("up", nil), .run("palette", nil)])
    #expect(feed(&engine, "j", .list) == [.run("down", nil)])
    #expect(map.keys(for: "down") == ["J", "j", "<Down>"])
    #expect(map.keys(for: "up") == ["j", "k"])
    #expect(map.keys(for: "nobody").isEmpty)
}

/// A letter is a slip there, and a chord with Command is not.
@MainActor @Test func aCommandCanKeepOutOfAMode() {
    let close = Command(id: "close", title: "close", keys: ["x", "<D-w>"], exceptIn: [.select]) { _, _ in }
    var engine = KeyEngine(bindings: KeyMap(commands: [close], views: [], user: []).bindings)
    #expect(feed(&engine, "x", .select) == [.none] && feed(&engine, "x", .reader) == [.run("close", nil)])
    #expect(engine.feed(Key("w", .command), mode: .select) == .run("close", nil))
    // Unless the user says so.
    engine = KeyEngine(bindings: KeyMap(commands: [close], views: [], user: file("select x close").keys).bindings)
    #expect(feed(&engine, "x", .select) == [.run("close", nil)])
}

@MainActor @Test func unknownCommandKeepsTheDefault() {
    let map = KeyMap(commands: [command("down", .reader, "j")], views: [], user: file("reader j dwon").keys)
    #expect(map.bindings == [binding(.reader, "j", "down")])
    #expect(problems(map).count == 1)
    #expect(problems(map).first?.contains("dwon") == true)
}

@MainActor @Test func aSequenceThatBeginsAnotherIsRefused() {
    let commands = [command("start", .reader, "gg"), command("tab", .any, "gt"), command("list-top", .list, "x")]
    let map = KeyMap(
        commands: commands, views: [], user: file("reader g tab\nlist g start\nany xy tab\nreader ggg tab\nselect gg tab").keys)
    #expect(
        map.bindings == [
            binding(.reader, "gg", "start"), binding(.any, "gt", "tab"), binding(.list, "x", "list-top"),
            binding(.select, "gg", "tab", line: 5),
        ])
    #expect(problems(map).count == 4)
    let first = problems(map).first ?? ""
    for word in ["g (tab)", "gg (start)"] { #expect(first.contains(word), "\(first)") }
}

/// Both ends of what can be wrong: what reading the file sees and what only `KeyMap` can know.
@MainActor private func problems(of text: String) -> [String] {
    let commands = [command("scroll-down", .reader, "j"), command("go-start", .reader, "gg")]
    let own = file(text)
    return own.problems.map(\.description) + problems(KeyMap(commands: commands, views: [], user: own.keys))
}

@MainActor
@Test(arguments: [
    ("reader K scrol-down", "scrol-down"), ("writer K scroll-down", "writer"), ("reader g scroll-down", "gg"),
    ("reader j<Esc> scroll-down", "Escape"), ("K", "="), ("reader <Foo> scroll-down", "<Foo>"),
])
func everyProblemWithKeysNamesItsLine(_ line: String, _ word: String) {
    let found = problems(of: "# mine\n\(line)\nreader J scroll-down")
    #expect(found.count == 1)
    #expect(found.first?.hasPrefix("Settings, line 2:") == true, "\(found)")
    #expect(found.first?.contains(word) == true, "\(found)")
}

@MainActor @Test func theFileKnowsAFeaturesOwnModes() {
    let views = [WorkspaceView(id: "nodes") { _, _ in NSViewController() }]
    let commands = [command("node-down", Mode("nodes"), "j"), command("zoom", Mode("map"), "z"), command("palette", .any, ":")]
    let own = file("nodes J node-down\nMap Z zoom\nnode x palette")
    let map = KeyMap(commands: commands, views: views, user: own.keys)
    var engine = KeyEngine(bindings: map.bindings)
    #expect(feed(&engine, "jJ:", Mode("nodes")) == [.run("node-down", nil), .run("node-down", nil), .run("palette", nil)])
    #expect(feed(&engine, "Z", Mode("map")) == [.run("zoom", nil)])
    #expect(feed(&engine, "J") == [.none])

    let problems = own.problems.map(\.description) + problems(map)
    #expect(problems.count == 1)
    #expect(problems.first?.hasPrefix("Settings, line 3:") == true, "\(problems)")
    for mode in ["reader", "select", "list", "any", "nodes", "map"] { #expect(problems.first?.contains(mode) == true, "\(mode)") }
}

/// What the user sees beside a command's name.
@Test(arguments: [
    ("gg", "gg"), ("gT", "gT"), ("<D-k>", "⌘K"), ("<D-Z>", "⇧⌘Z"), ("<C-d>", "⌃D"), ("<C-D-s>", "⌃⌘S"), ("<CR>", "↩"),
    ("<Esc>", "esc"), ("<Down>", "↓"), (":", ":"), ("<C-w>l", "⌃W l"), ("<A-j>", "⌥J"),
])
func keysAsTheUserSeesThem(_ text: String, _ shown: String) {
    #expect(Key.shown(keys(text)) == shown)
}

@MainActor @Test func theUsersOwnKeyIsTheOneShown() {
    let commands = [command("down", .reader, "j", "<Down>"), command("up", .reader)]
    #expect(KeyMap(commands: commands, views: [], user: []).shownKeys(for: "down") == "j")
    #expect(KeyMap(commands: commands, views: [], user: file("reader J down").keys).shownKeys(for: "down") == "J")
    #expect(KeyMap(commands: commands, views: [], user: []).shownKeys(for: "up") == nil)
}

/// A view may have a mode before any command uses it.
@MainActor @Test func aViewsModeIsKnownWithoutCommands() {
    let views = [WorkspaceView(id: "nodes") { _, _ in NSViewController() }]
    let own = file("nodes p palette")
    let map = KeyMap(commands: [command("palette", .any, ":")], views: views, user: own.keys)
    #expect(own.problems.isEmpty && problems(map).isEmpty)
    #expect(map.bindings.count == 2)
}

@MainActor @Test func badDefaultsAreProblems() {
    let commands = [
        command("a", .reader, "x"), command("b", .reader, "x"), command("c", .reader, "<Foo>"), command("d", .reader, "g<Esc>"),
    ]
    let map = KeyMap(commands: commands, views: [], user: [])
    #expect(map.bindings == [binding(.reader, "x", "a")])
    #expect(problems(map).count == 3)
}

// MARK: Key presses

private func press(_ typed: String, base: String? = nil, _ flags: NSEvent.ModifierFlags = []) -> Key? {
    NSEvent.key(typed, bare: base, flags).flatMap(Key.init(event:))
}

@Test func keyPresses() {
    #expect(press("j") == Key("j"))
    #expect(press("G", .shift) == Key("G"))
    #expect(press("$", .shift) == Key("$"))
    #expect(press("\u{4}", base: "d", .control) == Key("d", .control))
    #expect(press("\u{4}", base: "D", [.control, .shift]) == Key("d", .control))
    #expect(press("\t", base: "i", .control) == Key("i", .control))
    #expect(press("\t") == Key("\t"))
    #expect(press("k", .command) == Key("k", .command))
    #expect(press("z", base: "Z", [.command, .shift]) == Key("Z", .command))
    #expect(press("\r") == Key("\r"))
    #expect(press("\u{3}", .numericPad) == Key("\r"))
    #expect(press("\u{1B}") == Key.escape)
    #expect(press("\u{F700}", [.function, .numericPad]) == keys("<Up>").first)
}

@Test func otherLayouts() {
    // On a German keyboard, } is Option-9 and [ is Option-5.
    #expect(press("}", base: "9", .option) == Key("}"))
    // On a US one, Option-j types a letter nobody would bind.
    #expect(press("∆", base: "j", .option) == Key("j", .option))
    // Russian: the letter on the key is not Latin, but the chord is.
    #expect(press("k", base: "л", .command) == Key("k", .command))
    #expect(press("\u{4}", base: "в", .control) == Key("d", .control))
    // Caps Lock changes what is typed, not what a chord means.
    #expect(press("G", .capsLock) == Key("G"))
    #expect(press("K", [.command, .capsLock]) == Key("k", .command))
    // A dead key has typed nothing yet.
    #expect(press("", base: "e", .option) == Key("e", .option))
    #expect(press("") == nil)
}

@Test func onlyKeyDownIsAKey() throws {
    let up = try #require(NSEvent.key("j", type: .keyUp))
    #expect(Key(event: up) == nil)
}
