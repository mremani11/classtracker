import Foundation

/// Test-build switches for where Home's data comes from (Debug screen).
enum DataFlags {
    static let useFakeDataKey = "debug.useFakeData"
    static let countTestClassesKey = "debug.countTestClasses"

    /// On: Home shows a fully seeded fake history. Off: my live tracker sessions + fake friends.
    /// Default ON until the friends test week.
    static var useFakeData: Bool {
        get { UserDefaults.standard.object(forKey: useFakeDataKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: useFakeDataKey) }
    }

    /// On: test classes (home, library) count in my live stats, so a test class shows up on Home.
    /// Default ON in this test build. Real bets must run with it off.
    static var countTestClasses: Bool {
        get { UserDefaults.standard.object(forKey: countTestClassesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: countTestClassesKey) }
    }
}
