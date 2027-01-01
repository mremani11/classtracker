import Foundation

/// Test-build switches for where Home's data comes from (Debug screen).
enum DataFlags {
    static let useFakeDataKey = "debug.useFakeData"
    static let countTestClassesKey = "debug.countTestClasses"
    static let fakeCrewCountKey = "debug.fakeCrewCount"

    /// On: Home shows a fully seeded fake history. Off: my live tracker sessions + fake friends.
    /// Default ON until the friends test week.
    static var useFakeData: Bool {
        get { UserDefaults.standard.object(forKey: useFakeDataKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: useFakeDataKey) }
    }

    /// The fake data is only there because nothing else is: nobody chose it in Debug settings, and this phone
    /// has never been in a Crew (joining or starting one turns fake data off for good). Home then says that
    /// its people are examples, and no made-up badge or recap comes up.
    static var showsExamples: Bool { UserDefaults.standard.object(forKey: useFakeDataKey) == nil }

    /// Fake data mode: how many fake Crews I'm in (`SeedData.crews`): 2 by default, 10 for the long
    /// Crew list. Read on the next `AppDataModel.reload()`.
    static var fakeCrewCount: Int {
        get { UserDefaults.standard.object(forKey: fakeCrewCountKey) as? Int ?? 2 }
        set { UserDefaults.standard.set(newValue, forKey: fakeCrewCountKey) }
    }

    /// On: test classes (home, library) count in my live stats, so a test class shows up on Home. Only on this
    /// phone: my Crews never hear of them (`sendsTestClasses`). Default OFF.
    static var countTestClasses: Bool {
        get { UserDefaults.standard.object(forKey: countTestClassesKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: countTestClassesKey) }
    }

    /// Whether test classes go to my Crews like real ones. Only the two-phone test turns it on (`UITestHooks`); in the
    /// app itself it can't be.
    #if DEBUG
    static var sendsTestClasses = false
    #else
    static let sendsTestClasses = false
    #endif
}
