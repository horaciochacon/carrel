import Design
import Kit
import Library
import SwiftUI

/// Tags in the classifications that the user has set, each kept as a field in the paper's note.
@MainActor enum TagsFeature {
    static let feature = Feature(
        commands: [
            Command(
                id: "set-tags", title: "Tags…", keys: ["t"], exceptIn: [.select], menu: "Paper", standing: .first,
                isAvailable: { PaperCommands.target(in: $0) != nil && !$0.configuration.tags.isEmpty }
            ) { workspace, _ in
                if let key = PaperCommands.target(in: workspace) {
                    Shell.of(workspace).show(TagsForm(of: key, in: workspace), in: workspace)
                }
            },
            Command(
                id: "find-tag", title: "Papers with a Tag…", keys: ["T"], exceptIn: [.select], menu: "Go",
                isAvailable: { workspace in workspace.catalogue.papers.contains { Tag.isAny(on: $0, kinds: workspace.configuration.tags) } }
            ) { workspace, _ in choose(in: workspace) },
        ],
        panels: [PanelSection(id: "tags", order: 10) { AnyView(TagSection(paper: $0, workspace: $1)) }])

    private static func choose(in workspace: Workspace) {
        let tags = Tag.used(in: workspace)
        let counts = Tag.counts(in: workspace)
        let choices = Choices(heading: "Tags", prompt: "Show the papers with a tag", none: "No paper has a tag yet.") {
            tags.map { tag in Choice("\(tag.kind.title): \(tag.value)", note: "\(counts[tag] ?? 0)") }
        } choose: {
            tags[$0].show(in: workspace)
        }
        Shell.of(workspace).offer(choices, in: workspace)
    }
}

/// The paper's tags in the right panel.
private struct TagSection: View {
    let paper: Paper
    let workspace: Workspace

    var body: some View {
        let kinds = workspace.configuration.tags
        if !kinds.isEmpty {
            Flow {
                ForEach(Tag.of(paper, kinds: kinds), id: \.self) { tag in
                    Button {
                        tag.show(in: workspace)
                    } label: {
                        Chip(tag.value, colour: tag.kind.chip)
                    }
                    .buttonStyle(.plain).help("\(tag.kind.title). Show the papers with this tag.")
                    .accessibilityLabel("\(tag.kind.title): \(tag.value)")
                }
                Button {
                    workspace.run("set-tags")
                } label: {
                    Chip("Tags…", colour: .grey)
                }.buttonStyle(.plain).help("Choose tags")
            }
            .padding(.top, 12)
        }
    }
}
