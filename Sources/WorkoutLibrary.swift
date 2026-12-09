import SwiftUI

/// Built-in home and gym workouts, a simple weekly plan, and "Mark as done" logging.
enum WorkoutLibrary {
    struct Exercise: Hashable {
        let name: String
        let dose: String   // sets x reps, or time
        let how: String
        var videoURL: URL? {
            let q = (name + " exercise how to").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
            return URL(string: "https://www.youtube.com/results?search_query=\(q)")
        }
    }
    struct Workout: Identifiable, Hashable {
        let id: String
        let title: String
        let place: String  // home, gym
        let level: String  // beginner, intermediate
        let minutes: Int
        let type: String   // saved as the workout type
        let intro: String
        let exercises: [Exercise]
    }

    static func e(_ n: String, _ d: String, _ h: String) -> Exercise { Exercise(name: n, dose: d, how: h) }

    static let all: [Workout] = [
        Workout(id: "home-a", title: "Home full body A", place: "home", level: "beginner", minutes: 25, type: "Strength training",
                intro: "No equipment. Rest 60 seconds between sets.", exercises: [
            e("Sit to stand", "3 × 10", "Stand up from a chair without using your hands, then sit back down slowly."),
            e("Wall press-up", "3 × 10", "Hands on a wall at shoulder height, body straight, lower your chest towards the wall and push back."),
            e("Glute bridge", "3 × 12", "Lie on your back, knees bent. Squeeze your bum to lift your hips, pause, lower slowly."),
            e("Bird dog", "3 × 8 each side", "On hands and knees, reach one arm forward and the opposite leg back, keep your back flat."),
            e("Dead bug", "3 × 8 each side", "On your back, arms up, knees bent at 90°. Lower opposite arm and leg slowly, keep your lower back down."),
            e("Plank on knees", "3 × 20 s", "Forearms and knees on the floor, body in a straight line from head to knees."),
        ]),
        Workout(id: "home-b", title: "Home full body B", place: "home", level: "beginner", minutes: 25, type: "Strength training",
                intro: "No equipment. Rest 60 seconds between sets.", exercises: [
            e("Bodyweight squat", "3 × 10", "Feet shoulder-width, sit back and down as far as is comfortable, chest up, stand tall."),
            e("Incline press-up", "3 × 8", "Hands on a kitchen worktop or sturdy table. Lower your chest to the edge, push back up."),
            e("Reverse lunge", "3 × 8 each leg", "Step back, lower the back knee towards the floor, push through the front heel to stand."),
            e("Towel row", "3 × 10", "Loop a towel round a sturdy door handle (door closed), lean back and pull yourself in."),
            e("Side plank on knees", "3 × 15 s each side", "On your side, forearm under shoulder, knees bent, lift your hips."),
            e("Marching on the spot", "3 × 1 min", "Lift your knees high and pump your arms."),
        ]),
        Workout(id: "home-strength", title: "Home strength", place: "home", level: "intermediate", minutes: 35, type: "Strength training",
                intro: "Use dumbbells, kettlebell or a loaded backpack. Rest 60–90 seconds.", exercises: [
            e("Goblet squat", "4 × 12", "Hold a weight at your chest, squat down between your knees, stand tall."),
            e("Press-up", "4 × as many as you can, leaving 2 in the tank", "Hands just wider than shoulders, body straight, chest to just above the floor."),
            e("Romanian deadlift", "3 × 10", "Soft knees, push your hips back and lower the weight down your legs, back flat, stand up."),
            e("One-arm row", "4 × 10 each arm", "Hand on a chair, pull the weight to your hip, lower slowly."),
            e("Split squat", "3 × 10 each leg", "One foot forward, one back. Drop the back knee straight down, push up."),
            e("Side plank", "3 × 30 s each side", "On your side, forearm under shoulder, feet stacked, body straight."),
        ]),
        Workout(id: "home-hiit", title: "Home cardio circuit", place: "home", level: "intermediate", minutes: 20, type: "HIIT",
                intro: "40 seconds on, 20 seconds rest. Go round 4 times, with a minute's rest between rounds.", exercises: [
            e("Jumping jacks (or step jacks)", "40 s", "Jump or step your feet out as your arms go up."),
            e("Squat", "40 s", "Steady pace, full range."),
            e("Mountain climbers", "40 s", "Plank position, drive your knees in towards your chest in turn."),
            e("High knees", "40 s", "Run or march on the spot, knees to hip height."),
            e("Plank shoulder taps", "40 s", "In a high plank, tap each shoulder with the opposite hand, keep your hips still."),
        ]),
        Workout(id: "gym-a", title: "Gym full body A", place: "gym", level: "beginner", minutes: 40, type: "Strength training",
                intro: "Machines are easiest to start with. Rest 90 seconds. Pick a weight you could lift 2–3 more times.", exercises: [
            e("Leg press", "3 × 10", "Feet shoulder-width on the plate, lower until knees are at about 90°, press without locking out."),
            e("Chest press machine", "3 × 10", "Handles at chest height, press forward, return slowly."),
            e("Lat pulldown", "3 × 10", "Pull the bar to your upper chest, elbows down and back, control it up."),
            e("Leg curl machine", "2 × 12", "Curl your heels towards your bum, lower slowly."),
            e("Plank", "3 × 30 s", "Forearms and toes, body straight, squeeze your bum."),
        ]),
        Workout(id: "gym-b", title: "Gym full body B", place: "gym", level: "beginner", minutes: 40, type: "Strength training",
                intro: "Rest 90 seconds. Pick a weight you could lift 2–3 more times.", exercises: [
            e("Goblet squat", "3 × 10", "Hold a dumbbell at your chest, squat down between your knees, stand tall."),
            e("Shoulder press machine", "3 × 10", "Press the handles overhead, lower to ear level."),
            e("Seated cable row", "3 × 10", "Sit tall, pull the handle to your stomach, squeeze shoulder blades together."),
            e("Dumbbell Romanian deadlift", "3 × 10", "Soft knees, hips back, weights down your legs, back flat."),
            e("Dead bug", "3 × 8 each side", "On your back, lower opposite arm and leg slowly, lower back pressed down."),
        ]),
        Workout(id: "gym-upper", title: "Gym upper body", place: "gym", level: "intermediate", minutes: 50, type: "Strength training",
                intro: "Rest 2 minutes on the first two exercises, 90 seconds on the rest. Add weight when you hit the top of the rep range.", exercises: [
            e("Bench press", "4 × 6–8", "Feet down, shoulder blades back, lower the bar to mid-chest, press up."),
            e("Barbell row", "4 × 8–10", "Hinge forward, flat back, pull the bar to your lower ribs."),
            e("Overhead press", "3 × 8", "Standing, squeeze your bum, press the bar overhead, head through at the top."),
            e("Lat pulldown", "3 × 10", "Pull to upper chest, elbows down."),
            e("Dumbbell curl", "2 × 12", "Elbows by your sides, curl up, lower slowly."),
            e("Triceps pushdown", "2 × 12", "Elbows by your sides, push the rope down and apart."),
        ]),
        Workout(id: "gym-lower", title: "Gym lower body", place: "gym", level: "intermediate", minutes: 50, type: "Strength training",
                intro: "Rest 2 minutes on the first two exercises, 90 seconds on the rest.", exercises: [
            e("Back squat", "4 × 6–8", "Bar on upper back, brace, sit down between your hips, drive up."),
            e("Romanian deadlift", "3 × 8", "Soft knees, hips back, bar close to your legs, back flat."),
            e("Leg press", "3 × 10–12", "Controlled depth, don't lock out."),
            e("Walking lunge", "3 × 10 each leg", "Long steps, back knee towards the floor."),
            e("Standing calf raise", "3 × 15", "Up onto your toes, pause, lower all the way."),
            e("Hanging knee raise", "3 × 10", "Hang from a bar, lift your knees to your chest without swinging."),
        ]),
        Workout(id: "walk", title: "Brisk walk", place: "any", level: "any", minutes: 30, type: "Walking",
                intro: "Walk fast enough that you can talk but not sing. Good on rest days.", exercises: [
            e("Warm up", "5 min", "Easy pace."),
            e("Brisk walk", "20 min", "Arms swinging, slightly out of breath."),
            e("Cool down", "5 min", "Easy pace."),
        ]),
    ]

    /// The workouts that make up a week for this place and level, repeated to fill the days.
    static func week(place: String, level: String, days: Int) -> [Workout] {
        let ids: [String]
        switch (place, level) {
        case ("home", "beginner"): ids = ["home-a", "home-b"]
        case ("home", _): ids = ["home-strength", "home-hiit", "home-strength"]
        case ("gym", "beginner"): ids = ["gym-a", "gym-b"]
        default: ids = ["gym-upper", "gym-lower"]
        }
        let list = ids.compactMap { id in all.first { $0.id == id } }
        return (0..<max(1, days)).map { list[$0 % list.count] }
    }
}

struct WorkoutPlanView: View {
    @AppStorage("wkPlace") private var place = "home"
    @AppStorage("wkLevel") private var level = "beginner"
    @AppStorage("wkDays") private var days = 3
    @State private var thisWeek: Int?

    var body: some View {
        List {
            Section {
                Picker("Where", selection: $place) { Text("Home").tag("home"); Text("Gym").tag("gym") }
                    .pickerStyle(.segmented)
                Picker("Level", selection: $level) { Text("Beginner").tag("beginner"); Text("Intermediate").tag("intermediate") }
                    .pickerStyle(.segmented)
                Stepper("\(days) sessions a week", value: $days, in: 1...5)
            } header: { Text("Your plan") } footer: {
                Text("Workouts are optional. Even one or two strength sessions a week help you keep muscle while losing fat.")
            }

            Section {
                if let n = thisWeek {
                    ProgressView(value: Double(min(n, days)), total: Double(days)) {
                        Text("\(n) of \(days) done this week")
                    }
                    .tint(.brand)
                }
                ForEach(Array(WorkoutLibrary.week(place: place, level: level, days: days).enumerated()), id: \.offset) { i, w in
                    NavigationLink { WorkoutDetailView(workout: w) { Task { await load() } } } label: {
                        row(w, prefix: "Session \(i + 1)")
                    }
                }
            } header: { Text("This week") }

            Section("All workouts") {
                ForEach(WorkoutLibrary.all) { w in
                    NavigationLink { WorkoutDetailView(workout: w) { Task { await load() } } } label: { row(w, prefix: nil) }
                }
            }
            Section {
                NavigationLink { WorkoutsView() } label: { Label("Workout history", systemImage: "clock.arrow.circlepath") }
            }
        }
        .navigationTitle("Workouts")
        .task { await load() }
    }

    private func row(_ w: WorkoutLibrary.Workout, prefix: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let prefix { Text(prefix).font(.caption2.weight(.bold)).foregroundStyle(Color.brand) }
            Text(w.title)
            Text("\(w.minutes) min · \(w.exercises.count) exercises · \(w.place == "any" ? "anywhere" : w.place)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        if let d = try? await API.call("getWorkouts", [Parse.isoString(Date())], as: WorkoutsData.self) {
            thisWeek = d.weeks.last?.sessions
        }
    }
}

struct WorkoutDetailView: View {
    let workout: WorkoutLibrary.Workout
    var onLogged: () -> Void
    @State private var minutes = 0.0
    @State private var status: String?
    @State private var busy = false
    @State private var done: Set<String> = []

    var body: some View {
        List {
            Section { Text(workout.intro) }
            Section("Exercises") {
                ForEach(workout.exercises, id: \.self) { ex in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Button {
                                if done.contains(ex.name) { done.remove(ex.name) } else { done.insert(ex.name) }
                            } label: {
                                Image(systemName: done.contains(ex.name) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(done.contains(ex.name) ? Color.brand : .secondary)
                            }
                            .buttonStyle(.borderless)
                            Text(ex.name).font(.headline)
                            Spacer()
                            Text(ex.dose).font(.callout).foregroundStyle(Color.brand)
                        }
                        Text(ex.how).font(.callout).foregroundStyle(.secondary)
                        if let url = ex.videoURL {
                            Link(destination: url) { Label("Watch how", systemImage: "play.rectangle") }
                                .font(.caption).buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                Stepper("Took \(Int(minutes)) minutes", value: $minutes, in: 5...180, step: 5)
                Button(busy ? "Saving…" : "Mark as done") { log() }.bold().disabled(busy)
                if let status { Text(status).font(.callout) }
            } footer: {
                Text("Saves the workout to today's log, so it counts towards your goals and badges. If your Apple Watch already records it and sends it in, you don't need to do this too.")
            }
        }
        .navigationTitle(workout.title)
        .onAppear { if minutes == 0 { minutes = Double(workout.minutes) } }
    }

    private func log() {
        busy = true
        let start = Date().addingTimeInterval(-minutes * 60)
        let iso = ISO8601DateFormatter().string(from: start)
        let w: [String: Any] = ["start": iso, "type": workout.type, "durationMin": Int(minutes),
                                "source": "PR app: \(workout.title)"]
        Task {
            defer { busy = false }
            do {
                try await API.run("ingestHealth", [["workouts": [w]]])
                status = "✅ Logged. Well done!"
                onLogged()
            } catch { status = "❌ \(error.localizedDescription)" }
        }
    }
}
