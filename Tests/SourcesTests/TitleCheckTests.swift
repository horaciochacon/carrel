import Support
import Testing

@testable import Sources

private let words = "The cities of the region have grown faster than the models of their climate allow for, as we show below. "

private func isPlausible(_ title: String, _ text: String) -> Bool {
    TitleCheck.isPlausible(title, in: [text + "\nChi Xu, Ana Lee\n" + words])
}

@Test(arguments: [
    // Without the subtitle.
    ("Heat waves in growing cities – a study of one hundred places", "Heat waves in growing cities"),
    ("Heat waves in growing cities - a study of one hundred places", "Heat waves in growing cities"),
    ("Are cities too hot to live in? A study of one hundred places", "Are cities too hot to live in?"),
    ("Heat waves in growing cities. A study of one hundred places", "Heat waves in growing cities"),
    ("Heat: evidence from one hundred growing cities", "Evidence from one hundred growing cities\nHeat"),
    // In two languages.
    ("Heat waves in growing cities [Olas de calor en las ciudades]", "Olas de calor en las ciudades"),
    ("[Heat waves in growing cities]", "Heat waves in growing cities"),
    ("Olas de calor en las ciudades / Heat waves in growing cities", "Heat waves in growing cities"),
    (
        "Olas de calor en las ciudades = Heat waves in growing cities",
        "Heat waves in growing cities\nSummary\nOlas de calor en las ciudades"
    ),
    ("TNF-α and IFN-γ in heat", "TNF-alpha and IFN-gamma in heat"),
    ("TNF-alpha and IFN-gamma in heat", "TNF-α and IFN-γ in heat"),
    // Short, and all of it there.
    ("Malaria", "Seminar\nMalaria1"), ("Malaria control", "Malaria con-\ntrol"), ("Heat-related", "Heat-\nrelated"),
    ("Climate change", "CLIMATE\nCHANGE"),
])
func aTitleThatIsThereIsFound(title: String, text: String) {
    #expect(isPlausible(title, text))
}

@Test(arguments: [
    // What is there could stand in many papers.
    ("Climate change: health in the cities of tomorrow", "Climate change and the farms of the north"),
    ("Malaria: a history of its spread", "Malaria in the north"),
    ("Heat in the farms of the north: a systematic review and meta-analysis", "Rain and cities: a systematic review and meta-analysis"),
    ("Rain on the farms of the north: a randomised controlled trial", "Cold cities: a randomised controlled trial"),
    ("Malaria", "Antimalarials in the north"), ("Heat", "Wheat in the north"),
    ("TNF-α and IFN-γ in the cold", "Rain on the farms of the north"),
])
func aTitleThatIsNotThereIsMissed(title: String, text: String) {
    #expect(!isPlausible(title, text))
}

@Test func aShortTitleFarDownThePageIsNotTheTitle() {
    #expect(!isPlausible("Malaria", "Rain in the north\n" + String(repeating: words, count: 20) + "malaria"))
}

// MARK: Titles that differ in a word

private let burden = "Global, regional, and national burden of"
private let years = "1990–2019: a systematic analysis for the Global Burden of Disease Study 2019"

@Test(arguments: ["stroke", "asthma"])
func aPaperIsToldFromTheOneOnAnotherDisease(disease: String) {
    let other = disease == "stroke" ? "asthma" : "stroke"
    // The other disease is in the text too, as one among many.
    let text = "\(burden) \(other), \(years)\nBackground: \(other) is common, as is \(disease)."
    #expect(isPlausible("\(burden) \(other), \(years)", text))
    #expect(!isPlausible("\(burden) \(disease), \(years)", text))
}

@Test(arguments: [
    "a forecasting analysis for the Global Burden of Disease Study 2021",
    "a comparative risk assessment for the Global Burden of Disease Study 2019",
    "a systematic analysis for the Global Burden of Disease Study 2019",
    "a comprehensive demographic analysis for the Global Burden of Disease Study 2019",
    "a systematic analysis of 204 countries and territories, 1990–2019",
])
func aSubtitleOfManyPapersProvesNothing(subtitle: String) {
    #expect(!isPlausible("Heat in the farms of the north: \(subtitle)", "Rain in cities: \(subtitle)"))
    #expect(isPlausible("Rain in cities: \(subtitle)", "Rain in cities: \(subtitle)"))
}

@Test func theWayAWordIsPrintedDoesNotMatter() {
    let title = "\(burden) influenza and Ménière's disease, \(years)"
    #expect(
        isPlausible(
            title, "GLOBAL, REGIONAL, AND NATIONAL BUR-\nDEN OF IN\u{FB02}U-\nENZA AND MENIERE’S\nDISEASE, 1990-2019: A SYSTEMATIC ANALYSIS"
        ))
}

@Test func aTitleMayDifferALittleFromTheOneInTheRegistry() {
    let title = "Behavioural and occupational risks of heat"
    #expect(isPlausible(title, "Behavioral and occupation risks of heat"))
    #expect(!isPlausible(title, "Behavioral and dietary risks of heat"))
    // One word in many may be another.
    let long = "Heat, rain, wind, drought, floods and fires in ports, farms and cities of the north"
    #expect(isPlausible(long, long.replacing("drought", with: "dry spells")))
    #expect(!isPlausible(long, long.replacing("drought", with: "dry spells").replacing("floods", with: "waves")))
}

/// A list of a series, or of references, with nearly the same title again and again.
@Test(.timed) func manyNearCopiesOfATitleTakeNoTime() {
    let title = "\(burden) stroke in the northern provinces, \(years)"
    let list = (0..<200).map { "\(burden) malaria in the southern provinces \($0), \(years)" }.joined(separator: "\n")
    let start = ContinuousClock.now
    #expect(!isPlausible(title, list))
    #expect(ContinuousClock.now - start < .seconds(5))
    // With a letter wrong it is still found among them.
    #expect(isPlausible(title, list + "\n\(burden) strokes in the northern province, \(years)\n" + list))
}
