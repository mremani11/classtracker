import SwiftUI
import ClassDomain

/// Placeholder: replaced by the real Home screen (own stats, then circle rank and gap).
struct HomeTab: View {
    var body: some View {
        NavigationStack {
            Text("Home (coming in Step 2). Grace before class: \(Int(Attendance.graceBefore / 60)) min")
                .navigationTitle("Home")
        }
    }
}
