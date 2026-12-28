import Kit
import PaperPanel
import Reader

/// Everything the app is made of. Menus, keys, the palette, tabs and the right panel are all
/// built from this list, so a new feature takes one new line here and nothing else.
@MainActor let features: [Feature] = [
    ReaderFeature.feature,
    PaperPanelFeature.feature,
    LibraryFeature.feature,
    TagsFeature.feature,
]
