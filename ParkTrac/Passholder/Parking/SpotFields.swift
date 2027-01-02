import SwiftUI

/// The lot, drawn, with its section and row. One section of a form.
struct SpotFields: View {
    @Bindable var editor: SpotEditor
    /// What it says under the picture once the spot is saved
    var savedNote: String?

    var body: some View {
        Section {
            if hasPicture || hasMenus {
                card
            }
            if typesRow, let lot = editor.lot {
                LabeledContent(lot.rowLabel.isEmpty ? "Number" : lot.rowLabel) {
                    TextField(lot.rowPrompt, text: $editor.row)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .accessibilityIdentifier("spotRowField")
                }
            }
            if editor.asksAboutLocation {
                Toggle(isOn: $editor.usesLocation) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("I'm at my car now")
                        Text("Saves your GPS location, for walking back").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            lotMenu
        } footer: {
            if let note { Text(note) }
        }
    }

    private var hasPicture: Bool { editor.map != nil || editor.garage != nil }

    private var card: some View {
        VStack(spacing: 0) {
            if let map = editor.map {
                LotPicture(map: map, spot: editor.details, fix: editor.fix?.coordinate, me: editor.fix?.coordinate, zoomsIn: true) { section, row in
                    withAnimation(.easeInOut(duration: 0.25)) { editor.pick(section: section, row: row) }
                }
                .frame(height: 250)
            } else if let garage = editor.garage {
                garagePicker(garage)
                GaragePicture(garage: garage, spot: editor.details) { floor, block in
                    withAnimation(.easeInOut(duration: 0.2)) { editor.pick(floor, block) }
                }
            }
            menus
        }
        .buttonStyle(.borderless)   // each menu takes its own taps
        .listRowInsets(EdgeInsets())
    }

    // MARK: Lot

    @ViewBuilder
    private var lotMenu: some View {
        let name = editor.lotName.isEmpty ? "Choose your lot" : editor.lotName.hasSuffix("Garages") || editor.garage != nil ? editor.lotName : "\(editor.lotName) lot"
        Group {
            if editor.lots.count > 1 {
                Menu {
                    Picker("Lot", selection: Binding(get: { editor.lotName }, set: { name in withAnimation { editor.pick(lot: name) } })) {
                        ForEach(editor.lots) { Text($0.name).tag($0.name) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(name).font(.headline)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accentText)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Lot, \(editor.lotName.isEmpty ? "not picked" : editor.lotName)")
                .accessibilityIdentifier("spotLot")
            } else {
                Text(name).font(.headline).foregroundStyle(.primary)
            }
        }
        .textCase(nil)
    }

    @ViewBuilder
    private func garagePicker(_ garage: Garage) -> some View {
        if editor.garages.count > 1 {
            Picker("Garage", selection: Binding(get: { garage.name }, set: { name in withAnimation { editor.show(garage: name) } })) {
                ForEach(editor.garages) { Text($0.shortName).tag($0.name) }
            }
            .pickerStyle(.segmented)
            .padding(12)
        }
    }

    // MARK: Section and row

    private var typesRow: Bool {
        guard let lot = editor.lot, editor.rows.isEmpty else { return false }
        return lot.groups.isEmpty || !editor.sectionName.isEmpty
    }

    private var hasSections: Bool { editor.lot.map { !$0.groups.isEmpty && $0.levels == nil } ?? false }
    private var asksRow: Bool { !editor.rows.isEmpty || (editor.map != nil && editor.sectionName.isEmpty) }
    private var hasMenus: Bool { hasSections || editor.lot?.levels != nil || asksRow }

    @ViewBuilder
    private var menus: some View {
        if let lot = editor.lot {
            let rows = editor.rows
            if hasMenus {
                SideBySideMenus(count: [hasSections, lot.levels != nil, asksRow].filter { $0 }.count) {
                    if hasSections { sectionMenu(lot) }
                    if let levels = lot.levels { levelMenu(levels) }
                    if asksRow { rowMenu(lot, rows) }
                }
            }
        }
    }

    private func sectionMenu(_ lot: ParkingLot) -> some View {
        let isFloor = editor.garage.map { garage in garage.floors.allSatisfy { $0.blocks.count == 1 } } ?? false
        return SpotMenu(title: isFloor ? "Floor" : "Section", value: editor.sectionName, id: "spotSection") {
            Picker("Section", selection: Binding(get: { editor.sectionName }, set: { name in withAnimation { editor.pick(section: name) } })) {
                ForEach(Array(lot.groups.enumerated()), id: \.offset) { _, group in
                    if let name = group.name {
                        Section(name) { ForEach(group.sections.map(\.name), id: \.self) { Text($0).tag($0) } }
                    } else {
                        ForEach(group.sections.map(\.name), id: \.self) { Text($0).tag($0) }
                    }
                }
            }
        }
    }

    private func levelMenu(_ levels: ClosedRange<Int>) -> some View {
        SpotMenu(title: "Level", value: editor.level.map(String.init) ?? "", id: "spotLevel") {
            Picker("Level", selection: Binding(get: { editor.level ?? 0 }, set: { level in withAnimation { editor.pick(level: level) } })) {
                ForEach(Array(levels), id: \.self) { Text("Level \($0)").tag($0) }
            }
        }
    }

    private func rowMenu(_ lot: ParkingLot, _ rows: [String]) -> some View {
        SpotMenu(title: lot.rowLabel.isEmpty ? "Number" : lot.rowLabel, value: editor.row, id: "spotRow") {
            Picker("Row", selection: Binding(get: { editor.row }, set: { row in withAnimation { editor.pick(row: row) } })) {
                ForEach(rows, id: \.self) { Text($0).tag($0) }
            }
        }
        .disabled(rows.isEmpty)
    }

    // MARK: Words

    private var note: String? {
        if editor.isLocating { return "Finding where you're standing…" }
        if let savedNote, !editor.isTouched { return savedNote }
        if editor.lotName.isEmpty { return nil }
        let hasSection = editor.map?.section(editor.sectionName) != nil
        if editor.map != nil, !editor.sectionName.isEmpty, !hasSection { return "\(editor.sectionName) isn't on the drawing yet, but it will be saved." }
        switch editor.source {
        case .lotMap where !editor.isTouched:
            return "Found from where you're standing. Check it against the row sign, and tap the right row if it's off."
        case .savedSpots where !editor.isTouched:
            return "Guessed from spots you've saved here before. Change it if it's off."
        default: break
        }
        if editor.garage != nil { return "GPS can't tell floors apart, so tap yours." }
        if editor.map != nil { return hasSection ? "Tap your row, or pick it below the map." : "Tap your section on the map." }
        return nil
    }
}

/// Two menus that share a line, with a hairline between them; one under the other in large text
private struct SideBySideMenus<Content: View>: View {
    let count: Int
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout { content }
            .background(alignment: .center) {
                if count > 1, !typeSize.isAccessibilitySize { Theme.hairline.frame(width: 1).padding(.vertical, 12) }
            }
    }
}

private struct SpotMenu<Choices: View>: View {
    let title: String
    let value: String
    let id: String
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu { choices } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    // Not `.primary` and `.secondary`: in a menu those are shades of the tint
                    Text(title).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Text(value.isEmpty ? "Pick" : value)
                        .displayFont(21).foregroundStyle(Color(uiColor: value.isEmpty ? .secondaryLabel : .label))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentText)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(title), \(value.isEmpty ? "not picked" : value)")
        .accessibilityIdentifier(id)
    }
}
