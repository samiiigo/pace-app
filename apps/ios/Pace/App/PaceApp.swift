import SwiftUI

@main
struct PaceApp: App {
    @State private var plan = StudyPlan()

    var body: some Scene {
        WindowGroup {
            AppRouter(plan: $plan)
        }
    }
}
