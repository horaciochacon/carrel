import Design
import Library
import Sources
import SwiftUI

struct ZoteroPickerView: View {
    let form: ZoteroPicker

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FormField(
                    form: form, stop: ZoteroPicker.Stop.find, name: form.isChoosing ? "Find a collection" : "Find papers",
                    hint: form.isChoosing ? "Collection" : "Author, title or year", text: form.text
                ) { form.type($0) }
                if !form.isChoosing { collection }
            }
            if form.library != nil || form.problem == nil { list.frame(minHeight: 90, maxHeight: 296) }
            if form.isChoosing {
                FormNote("Return shows the marked collection, Escape goes back")
            } else {
                HStack(spacing: 12) {
                    Toggle(
                        "Bring my highlights and comments",
                        isOn: Binding {
                            form.bringsHighlights
                        } set: {
                            form.bringsHighlights = $0
                        }
                    )
                    .toggleStyle(.checkbox).type(.ui).fixedSize().padding(.horizontal, 5).padding(.vertical, 3).keyboardRing(
                        form.focus == ZoteroPicker.Stop.highlights)
                    Spacer()
                    Text(
                        form.focus == ZoteroPicker.Stop.find
                            ? "↑ ↓ moves, Tab goes to the list" : "j k moves, Space ticks, / finds, c shows collections"
                    )
                    .type(.small).foregroundStyle(Color.theme(Theme.soft)).lineLimit(1)
                }
            }
        }
    }

    private var collection: some View {
        Button {
            form.showCollections()
        } label: {
            HStack(spacing: 6) {
                Text(form.collection?.name ?? "All of Zotero").type(.ui).lineLimit(1).truncationMode(.middle).foregroundStyle(
                    Color.theme(Theme.ink))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.theme(Theme.soft))
            }
            .padding(.horizontal, 11).frame(height: 30).frame(maxWidth: 210)
            .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: Metrics.corner)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize(horizontal: true, vertical: false).keyboardRing(form.focus == ZoteroPicker.Stop.collection)
        .accessibilityLabel("Collection: \(form.collection?.name ?? "all of Zotero")")
    }

    @ViewBuilder private var list: some View {
        if form.library != nil, form.count == 0 {
            Text(form.isChoosing ? "No such collection." : "Nothing in Zotero fits.").type(.ui).foregroundStyle(Color.theme(Theme.soft))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    // Rows made anew, as those of papers would go on standing where the collections come.
                    LazyVStack(spacing: 0) {
                        if form.isChoosing {
                            ForEach(Array(form.places.enumerated()), id: \.offset) { place, collection in
                                row(at: place) { words(of: collection) }
                            }
                        } else {
                            ForEach(Array(form.papers.enumerated()), id: \.offset) { place, paper in row(at: place) { words(of: paper) } }
                        }
                    }
                }
                .id(form.isChoosing)
                .onAppear { scroll.scrollTo(form.marked) }
                .onChange(of: form.row) { scroll.scrollTo(form.marked) }
                .onChange(of: form.text) { scroll.scrollTo(0, anchor: .top) }
            }
            .keyboardRing(form.focus == ZoteroPicker.Stop.list)
        }
    }

    private func row(at place: Int, @ViewBuilder words: () -> some View) -> some View {
        Button {
            form.tick(place)
        } label: {
            HStack(spacing: 10, content: words).padding(.horizontal, 10).frame(height: 30).ground(isOn: form.isMarked(place))
        }
        .buttonStyle(.plain).id(place).accessibilityAddTraits(form.isMarked(place) ? .isSelected : [])
    }

    @ViewBuilder private func words(of paper: ZoteroPaper) -> some View {
        let isTicked = form.ticked.contains(paper.id)
        Image(systemName: isTicked ? "checkmark.square.fill" : "square").font(.system(size: 13))
            .foregroundStyle(Color.theme(isTicked ? Theme.link : Theme.faint)).accessibilityLabel(isTicked ? "Ticked" : "Not ticked")
        Text([paper.authors, paper.year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " "))
            .type(.ui).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.theme(Theme.soft)).frame(width: 150, alignment: .leading)
        Text(paper.title.isEmpty ? "No title" : paper.title).type(.ui).lineLimit(1).foregroundStyle(Color.theme(Theme.ink))
            .frame(maxWidth: .infinity, alignment: .leading).help(paper.title)
        Text(state(of: paper)).type(.small).lineLimit(1).foregroundStyle(Color.theme(form.known[paper.id] != nil ? Theme.link : Theme.soft))
            .fixedSize()
    }

    private func state(of paper: ZoteroPaper) -> String {
        let count = paper.highlightCount
        let pdfs = paper.pdfs.count { $0.file != nil }
        let has = form.known[paper.id] != nil ? "in Carrel" : pdfs == 0 ? "no PDF" : pdfs == 1 ? "PDF" : "\(pdfs) PDFs"
        return count == 0 ? has : "\(has) · \(count) \(count == 1 ? "highlight" : "highlights")"
    }

    @ViewBuilder private func words(of collection: ZoteroCollection?) -> some View {
        // Where it stands is clear from the list only while all are in it.
        let isAlone = !form.text.isEmpty, path = collection?.path ?? []
        Text(collection?.name ?? "All of Zotero").type(.ui).lineLimit(1).foregroundStyle(Color.theme(Theme.ink))
            .padding(.leading, isAlone ? 0 : CGFloat(path.count) * 16)
        let group = [collection?.group].compactMap(\.self)
        Text((isAlone ? group + path : path.isEmpty ? group : []).joined(separator: " / "))
            .type(.small).lineLimit(1).foregroundStyle(Color.theme(Theme.soft))
        Spacer(minLength: 0)
        if collection?.id == form.collection?.id {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.theme(Theme.link))
                .accessibilityLabel("Shown now")
        }
    }
}
