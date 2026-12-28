import Design
import SwiftUI

struct AddPaperView: View {
    let form: AddPaper

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if form.offersKinds, let owner = form.owner {
                Segments(
                    [
                        .init(id: AddPaper.Kind.part.rawValue, label: "Another PDF"),
                        .init(id: AddPaper.Kind.paper.rawValue, label: "New Paper"),
                    ],
                    chosen: form.kind.rawValue
                ) { id in
                    form.go(to: AddPaper.Stop.kind)
                    if let kind = AddPaper.Kind(rawValue: id) { form.choose(kind) }
                }
                .keyboardRing(form.focus == AddPaper.Stop.kind)
                .accessibilityElement(children: .contain).accessibilityLabel("Another PDF of \(owner.title), or a new paper")
                .padding(.bottom, 4)
            }
            if form.kind == .part { part } else { paper }
        }
    }

    @ViewBuilder private var part: some View {
        if let owner = form.owner { FormNote("Goes with “\(owner.title)”.").padding(.bottom, 4) }
        FormRow(name: "Name") {
            FormField(form: form, stop: AddPaper.Stop.label, name: "Name of this PDF", text: form.label) { form.label = $0 }
        }
        pdf
    }

    @ViewBuilder private var paper: some View {
        FormRow(name: "DOI") {
            FormField(form: form, stop: AddPaper.Stop.doi, name: "DOI", hint: "Paste a DOI, its address or an arXiv number", text: form.doi)
            {
                form.write(doi: $0)
            }
        }
        if form.offersDOI {
            beside {
                FormNote("This DOI is left out, as it may be another paper's.")
                FormButton(form: form, stop: AddPaper.Stop.use, title: "Use This DOI") { form.useDOI() }
            }
        } else if let known = form.known {
            beside {
                FormNote("Already in the library: “\(known.title)”.")
                if form.offersKnown {
                    FormButton(form: form, stop: AddPaper.Stop.add, title: "Add This PDF to It…") { form.addPart(to: known) }
                }
            }
        }
        if let owner = form.supplement {
            beside {
                FormButton(
                    form: form, stop: AddPaper.Stop.supplement,
                    title: "Add It to “\(TypeStyle.ui.fitted(owner.title, width: 230, lines: 1))”…"
                ) {
                    form.addPart(to: owner)
                }
            }
        }
        if let doubt = form.doubt { beside { Warning(doubt) } }
        if form.offersByHand {
            beside { FormButton(form: form, stop: AddPaper.Stop.byHand, title: "Add by Hand Without Waiting") { form.addByHand() } }
        }
        FormRow(name: "Title") {
            FormField(form: form, stop: AddPaper.Stop.title, name: "Title", text: form.details.title) { form.write(title: $0) }
        }
        FormRow(name: "Authors") {
            FormField(
                form: form, stop: AddPaper.Stop.authors, name: "Authors", hint: "Xu, Chi; Kohler, Tim; {World Bank} for an organisation",
                text: form.details.authors
            ) {
                form.write(authors: $0)
            }
        }
        FormRow(name: "Year") {
            FormField(form: form, stop: AddPaper.Stop.year, name: "Year", text: form.details.year) { form.write(year: $0) }.frame(width: 90)
            VStack(alignment: .leading, spacing: 1) {
                if let key = form.key {
                    Text("@\(key)").type(.mono).foregroundStyle(Color.theme(Theme.soft)).lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel("Citation key \(key)")
                }
                if !form.names.isEmpty {
                    Text(form.names).type(.small).foregroundStyle(Color.theme(Theme.soft)).lineLimit(1)
                        .help("How the authors are read: \(form.names)").accessibilityLabel("Authors read as \(form.names)")
                }
            }
            Spacer(minLength: 0)
        }
        pdf
    }

    private var pdf: some View {
        FormRow(name: "PDF") {
            if let file = form.pdf {
                Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(Color.theme(Theme.soft)).accessibilityHidden(true)
                Text(file.lastPathComponent).type(.ui).foregroundStyle(Color.theme(Theme.ink)).lineLimit(1).truncationMode(.middle)
            }
            FormButton(form: form, stop: AddPaper.Stop.pdf, title: form.pdf == nil ? "Choose a PDF…" : "Change…") { form.choosePDF() }
            Spacer(minLength: 0)
        }
    }

    /// In line with the fields.
    private func beside(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) { content() }.padding(.leading, 78)
    }
}
