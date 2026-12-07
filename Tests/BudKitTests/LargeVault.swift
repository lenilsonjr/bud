import Foundation
@testable import BudKit

/// A made-up vault of about two thousand buds in the newsletter world: a dozen areas, one folder
/// of 1,300 dated issue notes whose bodies link to other notes, to-dos under some, and a few
/// buds that are a folder and a file at once. The ids are the same on every call.
enum LargeVault {
    static let areas = [
        "Launch the newsletter", "Garden club", "Printing", "Readers", "Sponsors", "Back issues",
        "Photography", "Recipes", "Events", "Design notes", "Side project", "Routines",
    ]

    /// The vault as a tree, a memory vault's way: a bud's path is its id.
    static func tree() -> Tree {
        var buds: [Bud] = []
        var made = 0
        func id() -> UUID {
            made += 1
            return UUID(uuidString: String(format: "1a2e0000-0000-4000-8000-%012d", made))!
        }
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        @discardableResult
        func add(_ text: String, under parent: UUID, state: BudState? = nil, body: String = "", order: Double) -> Bud {
            let bud = Bud(id: id(), text: text, state: state, parent: parent, order: order, body: body, created: start.addingTimeInterval(Double(made)))
            buds.append(bud)
            return bud
        }
        let areaBuds = areas.enumerated().map { add($1, under: rootID, order: Double($0)) }
        // The issue notes: one a day, each linking to the two before it and to an area.
        let issues = add("Issue notes", under: areaBuds[0].id, order: 0)
        var titles: [String] = []
        for day in 0..<1300 {
            let date = DayText.fileDate(start.addingTimeInterval(Double(day) * 86_400))
            let title = "Issue \(day + 1) notes \(date)"
            var links = titles.suffix(2).map { "See [[\($0)]]." }
            links.append("Filed under [[\(areas[day % areas.count])]].")
            let note = add(title, under: issues.id, body: links.joined(separator: "\n") + "\n\nOne story, one tip, one date.", order: Double(day))
            titles.append(title)
            if day % 25 == 0 {
                add("Proofread issue \(day + 1)", under: note.id, state: day % 50 == 0 ? .done : .open, order: 0)
                add("Send issue \(day + 1)", under: note.id, state: .open, order: 1)
            }
        }
        // Each area: notes, to-dos, and a project whose body links a to-do elsewhere.
        for (a, area) in areaBuds.enumerated() {
            for n in 0..<40 {
                let state: BudState? = n % 3 == 0 ? .open : (n % 7 == 0 ? .done : nil)
                add("\(area.text) note \(n + 1)", under: area.id, state: state, order: Double(n + 1))
            }
            let linked = a == 0 ? "- [[Send issue 1]]\n- [[Send issue 26]]" : ""
            let project = add("Plan \(area.text.lowercased())", under: area.id, state: .open, body: linked, order: 50)
            for step in 0..<4 {
                add("Step \(step + 1) for \(area.text.lowercased())", under: project.id, state: step == 0 ? .done : .open, order: Double(step))
            }
            // A bud that is a folder and a file: a body and children of its own.
            let both = add("\(area.text) handbook", under: area.id, body: "How the \(area.text.lowercased()) runs. See [[\(titles[a * 90])]].", order: 60)
            for page in 0..<3 {
                add("Handbook page \(page + 1)", under: both.id, body: "Kept short.", order: Double(page))
            }
        }
        return Tree(buds: buds)
    }

    /// The same vault as a memory vault's records.
    static func records() -> [BudRecord] { tree().records() }
}
