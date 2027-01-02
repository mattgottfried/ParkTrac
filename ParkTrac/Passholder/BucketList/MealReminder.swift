import Foundation

/// "Did you eat here?": restaurants you had a reservation at or bought food from that aren't
/// ticked off yet (pure, unit tested).
enum MealReminder {
    struct Place: Equatable {
        let id: UUID
        let name: String
        let park: String
        let resort: String
        /// Ticked off, closed, or a stand (`FoodStands`)
        let isDone: Bool
        /// The name without accents and punctuation, worked out once: there are hundreds of places
        let key: String

        init(id: UUID = UUID(), name: String, park: String, resort: String, isDone: Bool = false) {
            (self.id, self.name, self.park, self.resort, self.isDone) = (id, name, park, resort, isDone)
            key = PlaceDiscounts.key(name)
        }
    }

    enum Source: Equatable { case reservation, mobileOrder, purchase }

    struct Meal: Equatable {
        /// As you typed or picked it
        let name: String
        /// "" when it isn't known: reservations don't say
        var park = ""
        let resort: String
        let date: Date
        let source: Source
        /// You've eaten by now
        let over: Date
    }

    struct Ask: Identifiable, Equatable {
        let place: Place
        let meal: Meal
        /// The resort, place and day: a dinner you booked and paid for is one meal
        let id: String
    }

    /// Older meals aren't asked about
    static let days = 14
    private static let hour: TimeInterval = 3_600

    // MARK: What counts

    static func reservation(_ name: String, resort: String, date: Date, isMobileOrder: Bool, pickupEnd: Date?, isCompleted: Bool) -> Meal {
        let over = isCompleted ? date : isMobileOrder ? (pickupEnd ?? date).addingTimeInterval(hour / 2) : date.addingTimeInterval(hour * 1.5)
        return Meal(name: name, resort: resort, date: date, source: isMobileOrder ? .mobileOrder : .reservation, over: over)
    }

    static func purchase(_ name: String, park: String, resort: String, date: Date) -> Meal {
        Meal(name: name, park: park, resort: resort, date: date, source: .purchase, over: date)
    }

    // MARK: Matching

    /// The Bucket List's entry for a meal. nil when none fits, or when more than one does.
    static func place(for meal: Meal, in places: [Place]) -> Place? {
        let name = PlaceDiscounts.key(meal.name)
        guard !name.isEmpty else { return nil }
        let mine = places.filter { $0.resort == meal.resort }
        let same = mine.filter { $0.key == name }
        if !same.isEmpty { return only(same, park: meal.park) }
        // "Le Cellier" for "Le Cellier Steakhouse", or the other way round. Short words fit too much.
        guard name.count >= 6 else { return nil }
        return only(mine.filter { $0.key.count >= 6 && ($0.key.hasPrefix(name) || name.hasPrefix($0.key)) }, park: meal.park)
    }

    private static func only(_ places: [Place], park: String) -> Place? {
        // The saved park can be the one you were in that day, so it only settles two with one name
        if places.count == 1 { return places[0] }
        let here = park.isEmpty ? [] : places.filter { VisitRules.isSamePark($0.park, park) }
        return here.count == 1 ? here[0] : nil
    }

    // MARK: What to ask

    /// For the card: one per restaurant, the newest first.
    static func asks(_ meals: [Meal], places: [Place], dismissed: Set<String>, now: Date, timeZone: TimeZone) -> [Ask] {
        var seen = Set<UUID>()
        return everyMeal(meals.filter { $0.over <= now }, places: places, dismissed: dismissed, now: now, timeZone: timeZone)
            .filter { seen.insert($0.place.id).inserted }
    }

    /// For notifications: each meal, also those still to come. Tonight's dinner is asked about even
    /// with a table booked there again next week.
    static func everyMeal(_ meals: [Meal], places: [Place], dismissed: Set<String>, now: Date, timeZone: TimeZone) -> [Ask] {
        let oldest = now.addingTimeInterval(-Double(days) * 24 * hour)
        var found: [String: Ask] = [:]
        for meal in meals.sorted(by: { $0.date < $1.date }) where meal.date > oldest {
            guard let place = place(for: meal, in: places), !place.isDone else { continue }
            let ask = Ask(place: place, meal: meal, id: key(place, on: meal.date, timeZone: timeZone))
            // Paying for the dinner you'd booked is the same meal, so the reservation stays
            guard !dismissed.contains(ask.id), found[ask.id] == nil else { continue }
            found[ask.id] = ask
        }
        return found.values.sorted { ($0.meal.date, $0.id) > ($1.meal.date, $1.id) }
    }

    /// The resort comes first, so a notification can open the right one
    static func key(_ place: Place, on date: Date, timeZone: TimeZone) -> String {
        [place.resort, place.key, PlaceDiscounts.key(place.park), day(date, timeZone: timeZone)].joined(separator: "|")
    }

    static func resort(ofKey key: String) -> ParkGroup? {
        key.components(separatedBy: "|").first.flatMap(ParkGroup.init(rawValue:))
    }

    /// Answers about meals too old to ask about again
    static func prune(_ dismissed: Set<String>, now: Date, timeZone: TimeZone) -> Set<String> {
        let oldest = day(now.addingTimeInterval(-Double(days + 2) * 24 * hour), timeZone: timeZone)
        return dismissed.filter { ($0.components(separatedBy: "|").last ?? "") >= oldest }
    }

    private static func day(_ date: Date, timeZone: TimeZone) -> String { WaitTimesViewModel.dayString(date, in: timeZone) }

    // MARK: When to notify

    /// Half an hour after a table or pickup should be over, an hour after paying, and never at
    /// night. nil when it's too late to be worth it (the card still asks).
    static func notifyAt(_ meal: Meal, now: Date, timeZone: TimeZone) -> Date? {
        let wait = meal.source == .purchase ? hour : hour / 2
        // Lunch logged in the evening still gets one
        let planned = max(meal.over.addingTimeInterval(wait), meal.date > now.addingTimeInterval(-24 * hour) ? now.addingTimeInterval(hour / 4) : .distantPast)
        let time = daytime(planned, timeZone: timeZone)
        return time > now ? time : nil
    }

    /// 9 AM to 10 PM at the parks, or the next morning
    static func daytime(_ date: Date, timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let hour = calendar.component(.hour, from: date)
        if (9..<22).contains(hour) { return date }
        let day = hour >= 22 ? calendar.date(byAdding: .day, value: 1, to: date) ?? date : date
        return calendar.date(bySettingHour: 9, minute: 30, second: 0, of: day) ?? date
    }

    // MARK: Words

    /// "Reservation yesterday, 6:30 PM", "Lunch you logged today"
    static func why(_ meal: Meal, now: Date, timeZone: TimeZone) -> String {
        let day = dayWord(meal.date, now: now, timeZone: timeZone)
        switch meal.source {
        case .reservation: return "Reservation \(day), \(time(meal.date, timeZone: timeZone))"
        case .mobileOrder: return "Mobile order \(day), \(time(meal.date, timeZone: timeZone))"
        case .purchase:    return "\(mealName(meal.date, timeZone: timeZone)) you logged \(day)"
        }
    }

    /// "EPCOT, yesterday at 6:30 PM"
    static func place(_ ask: Ask, now: Date, timeZone: TimeZone) -> String {
        "\(ask.place.park), \(dayWord(ask.meal.date, now: now, timeZone: timeZone)) at \(time(ask.meal.date, timeZone: timeZone))"
    }

    private static func mealName(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        switch calendar.component(.hour, from: date) {
        case 4..<11:  return "Breakfast"
        case 11..<16: return "Lunch"
        default:      return "Dinner"
        }
    }

    private static func dayWord(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return "today" }
        if days == 1 { return "yesterday" }
        var style = Date.FormatStyle(timeZone: timeZone)
        style = days < 7 ? style.weekday(.wide) : style.month(.abbreviated).day()
        return "on " + date.formatted(style)
    }

    private static func time(_ date: Date, timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
    }
}
