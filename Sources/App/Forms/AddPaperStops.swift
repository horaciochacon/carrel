import Kit

/// The stops of the form, and what keys do at those without text.
extension AddPaper {
    enum Stop {
        static let kind = "kind", label = "label", pdf = "pdf"
        static let doi = "doi", use = "use", add = "add-to-known", supplement = "supplement", byHand = "by-hand"
        static let title = "title", authors = "authors", year = "year"
    }

    var stopsNow: [Form.Stop] {
        var stops: [Form.Stop] = offersKinds ? [.keys(Stop.kind)] : []
        guard kind == .paper else { return stops + [.text(Stop.label), .keys(Stop.pdf)] }
        stops.append(.text(Stop.doi))
        if offersDOI { stops.append(.keys(Stop.use)) }
        if offersKnown { stops.append(.keys(Stop.add)) }
        if supplement != nil { stops.append(.keys(Stop.supplement)) }
        if offersByHand { stops.append(.keys(Stop.byHand)) }
        return stops + [.text(Stop.title), .text(Stop.authors), .text(Stop.year), .keys(Stop.pdf)]
    }

    func pressed(_ key: Key, at stop: String) {
        if stop == Stop.kind, key.isSpace || key.isForward || key.isBack { return choose(kind == .part ? .paper : .part) }
        guard key.isSpace else { return }
        switch stop {
        case Stop.pdf: choosePDF()
        case Stop.use: useDOI()
        case Stop.add: if let known { addPart(to: known) }
        case Stop.supplement: if let supplement { addPart(to: supplement) }
        case Stop.byHand: addByHand()
        default: break
        }
    }
}
