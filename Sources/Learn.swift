import SwiftUI

/// Short articles and daily tips, written for this app. General information, not medical advice.
enum Learn {
    struct Article: Identifiable, Hashable {
        let id: String
        let title: String
        let icon: String
        let topic: String
        let body: String
    }

    /// The tip of the day. Leaves out tips that mention medicine, so nothing
    /// on the main screens gives away a GLP-1 plan.
    static func tip(for iso: String) -> String {
        let pool = tips.filter { !$0.contains("GLP-1") }
        let n = iso.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }
        return pool[abs(n) % pool.count]
    }

    static let topics = ["Getting started", "Eating well", "Your weight", "Moving more", "GLP-1 medicine", "Keeping it off"]

    static let tips: [String] = [
        "Build each meal around a protein: eggs, chicken, fish, Greek yogurt, beans, lean mince or tofu.",
        "Daily weight can swing 1–4 lb from water and salt. Watch the trend line, not today's number.",
        "Half a plate of veg adds fibre and volume for very few calories.",
        "Log food as you eat it, not at the end of the day. It's quicker and more accurate.",
        "Weigh yourself first thing, after the toilet, before food or drink, in the same clothes (or none).",
        "A 10-minute walk after a meal is an easy way to add 1,000+ steps.",
        "Drinks count. A large latte can be 200+ kcal; a pint of lager about 200.",
        "Plan treats instead of banning them. A planned treat is a choice, not a slip.",
        "Short sleep raises appetite. Protecting your sleep makes the next day's eating easier.",
        "Swap white bread and pasta for wholemeal to roughly double the fibre.",
        "Keep a few go-to meals saved as recipes so logging them takes one tap.",
        "Cooking oil is about 120 kcal a tablespoon. Spray oil or measuring it makes a big difference.",
        "A plateau of 1–3 weeks is normal. Keep going; the trend usually drops again.",
        "Frozen veg and berries are as good as fresh, and they don't go off.",
        "Thirsty and hungry feel similar. Have a glass of water and wait ten minutes.",
        "Eating out? Pick the protein first, ask for sauces on the side, and log your best guess.",
        "Strength training twice a week helps keep muscle while you lose fat.",
        "Weekends often undo the week. Check Patterns to see if that's happening for you.",
        "Beans and lentils give protein and fibre together, and they're cheap.",
        "Getting close to your goal? Try the Maintain plan for a few weeks to practise staying there.",
        "On GLP-1 medicine, eat protein first at each meal, before you feel full.",
        "Don't save all your calories for the evening; you're more likely to overeat when very hungry.",
        "Use the barcode scanner for packaged food: it's quicker and more accurate than guessing.",
        "Aim to be consistent, not perfect. A good week matters more than a perfect day.",
        "Fakeaways at home are often half the calories of the takeaway, with more protein.",
        "Greek yogurt with berries is a high-protein, high-fibre pudding.",
        "Steps add up: take the stairs, park further away, walk during phone calls.",
        "If a food grade is D or E, that doesn't make it banned. Just count it and enjoy it.",
        "Re-check portion sizes now and then with scales. Portions creep up over time.",
        "Celebrate non-scale wins: clothes fitting better, more energy, walking further.",
    ]

    static let articles: [Article] = [
        Article(id: "how", title: "How your plan works", icon: "map", topic: "Getting started", body: """
        Your body burns a certain number of calories a day, called **maintenance**. Eat less than that and you lose weight; eat about the same and you stay the same.

        At the start the app estimates maintenance from your height, weight, age and activity. After a few weeks of logging food and weighing in, it **learns your real number** by comparing what you ate with how your trend weight changed. That's more accurate than any formula.

        ## Your plan sets the gap
        - **Lose weight, moderate:** about 500 kcal a day under maintenance, roughly 1 lb a week.
        - **Lose weight, intense:** about 750 kcal a day, never more than a quarter of your maintenance.
        - **Maintain:** no deficit, with a 3 lb band around your goal weight.
        - **Support GLP-1:** a small 300 kcal deficit, because the medicine already cuts your appetite. The focus is getting enough protein and fibre.

        ## Activity
        If you have an Apple Watch, calories you burn moving are added to your target during the day, so active days give you more food.

        ## Protein and fibre
        Protein helps you keep muscle and stay full. Fibre keeps you full and helps digestion. Both targets are set for you and shown on Today.
        """),
        Article(id: "trend", title: "Trend weight vs the scale", icon: "chart.line.downtrend.xyaxis", topic: "Your weight", body: """
        Your weight can move 1–4 lb from one day to the next without any change in fat. Salt, carbs, water, hormones, a late meal and the toilet all play a part.

        The app smooths your weigh-ins into a **trend weight**. It moves slowly and ignores the daily noise, so it shows what's really happening.

        ## Tips
        - Weigh in every morning, or as often as you can. More weigh-ins make a better trend.
        - Same time, same conditions: after the toilet, before food and drink.
        - A big jump after a takeaway or a weekend away is mostly water. It usually goes in 2–4 days.
        - Judge progress over weeks, not days.
        """),
        Article(id: "protein", title: "Protein: why and how", icon: "bolt.heart", topic: "Eating well", body: """
        Protein keeps you fuller for longer than carbs or fat, and it helps you hold on to muscle while you lose fat. Your body also uses more energy digesting it.

        ## Easy protein (roughly, per portion)
        - Chicken breast, 150 g: 35 g
        - Tin of tuna: 25 g
        - Greek yogurt 0%, 200 g: 20 g
        - 3 eggs: 19 g
        - Lean beef mince, 125 g: 26 g
        - Cottage cheese, 150 g: 17 g
        - Tin of beans or lentils, drained: 15–20 g
        - Protein shake: 20–25 g

        ## How to hit your target
        Spread it across the day: about a quarter of your target at each meal, plus a high-protein snack. Start each meal with the protein part.
        """),
        Article(id: "fibre", title: "Fibre: the easy wins", icon: "leaf", topic: "Eating well", body: """
        Most people in the UK eat about 20 g of fibre a day; the recommendation is 30 g. Fibre fills you up, feeds your gut and keeps you regular.

        ## Easy swaps
        - White bread → wholemeal or seeded
        - White pasta or rice → wholewheat pasta or brown rice
        - Sugary cereal → porridge oats or bran flakes
        - Add a tin of beans or lentils to mince dishes and soups
        - Fruit with skins on: apples, pears, berries
        - Frozen peas, broccoli and mixed veg with dinner

        Increase fibre gradually and drink more water as you do.
        """),
        Article(id: "density", title: "Food grades (nutrient density)", icon: "a.circle", topic: "Eating well", body: """
        Every food in the app gets a grade from **A** to **E**. It measures how much protein and fibre you get for its calories.

        - **A:** very filling for the calories, e.g. chicken, fish, Greek yogurt, beans, most veg.
        - **B:** good, e.g. eggs, lean mince, oats, wholemeal bread.
        - **C:** average.
        - **D / E:** mostly energy, e.g. crisps, chocolate, biscuits, alcohol, oil.

        ## It isn't a ban list
        D and E foods are fine. They just fill you up less per calorie, so they use up more of your target. The grade only counts protein and fibre: it doesn't know about sugar, salt, fat or vitamins.

        Your whole day gets a grade too, on Today. Aim for most days to be B or better.
        """),
        Article(id: "treats", title: "No banned foods", icon: "birthday.cake", topic: "Eating well", body: """
        Banning foods usually backfires: you want them more, then have too much when you give in.

        ## Fit treats in instead
        - **Plan them.** Decide in the morning you'll have a chocolate bar after dinner, and log it.
        - **Portion them.** Put a serving in a bowl rather than eating from the bag.
        - **Keep about 10–15%** of your daily calories for things you enjoy.
        - **Big event?** Eat a bit lighter in the days around it rather than skipping it.

        One meal never ruins progress. Log it, move on.
        """),
        Article(id: "fakeaway", title: "Fakeaways and eating out", icon: "takeoutbag.and.cup.and.straw", topic: "Eating well", body: """
        Takeaways are often 1,000–2,000 kcal a meal, mostly from oil, sauces and big portions. Making them at home keeps the taste for far fewer calories. Try the fakeaway recipes in the Recipe library on the Food tab.

        ## When you do eat out
        - Choose grilled, tandoori or tomato-based dishes over creamy or deep-fried ones.
        - Share a side instead of having your own.
        - Ask for sauces and dressings on the side.
        - Start with protein and veg, then see how hungry you are.
        - Log your best guess. A rough log is far better than none.
        """),
        Article(id: "plateau", title: "Plateaus", icon: "pause.circle", topic: "Your weight", body: """
        A stall of 1–3 weeks is normal, especially after a good week or when your routine changes. Water retention can hide fat loss for a while.

        ## Before you change anything
        - Is the **trend** flat for 3+ weeks, not just the scale?
        - Are you logging everything, including drinks, oils and sauces?
        - Have portions crept up? Weigh a few foods again.
        - Has your activity dropped?

        As you lose weight, your maintenance drops too. The app recalculates it each day, so your target adjusts.
        """),
        Article(id: "steps", title: "Steps and everyday movement", icon: "figure.walk", topic: "Moving more", body: """
        Walking burns more calories over a week than most gym sessions, because you do so much more of it. Daily steps are one of the best predictors of keeping weight off.

        ## Ways to add steps
        - A 10-minute walk after meals
        - Walk during phone calls
        - Get off the bus a stop early, or park further away
        - Stairs instead of lifts

        Build up slowly: add about 1,000 a day each week until you reach your target.
        """),
        Article(id: "strength", title: "Why strength training helps", icon: "dumbbell", topic: "Moving more", body: """
        When you eat less, your body can lose muscle as well as fat. Strength training tells it to keep the muscle. That keeps you stronger, shapes how you look and helps keep your maintenance up.

        Two or three sessions a week is plenty. Use the Workouts section under More: there are home and gym plans for beginners and for people with more experience.

        ## Basics
        - Learn the movement before adding weight.
        - Finish each set with 1–3 reps left in the tank.
        - Add reps or weight a little at a time.
        - Rest days are part of the plan.
        """),
        Article(id: "sleep", title: "Sleep and appetite", icon: "bed.double", topic: "Keeping it off", body: """
        After a short night, the hormones that control hunger shift: you feel hungrier and crave sweet and salty food. Many people eat a few hundred calories more after poor sleep.

        The Patterns screen shows whether that happens to you.

        ## Better sleep
        - Same bedtime and wake time, even at weekends
        - Caffeine before early afternoon
        - Dark, cool bedroom
        - Phone away for the last half hour
        """),
        Article(id: "alcohol", title: "Alcohol", icon: "wineglass", topic: "Eating well", body: """
        Alcohol has 7 kcal per gram, nearly as much as fat, and it lowers your resolve around food.

        ## Rough calories
        - Pint of lager: 180–250
        - Large glass of wine (250 ml): about 230
        - Single spirit with diet mixer: about 60
        - Pint of cider: about 210

        Log drinks like food. Alternate with water, choose diet mixers and decide your limit before you start.
        """),
        Article(id: "glp1", title: "Eating well on GLP-1 medicine", icon: "syringe", topic: "GLP-1 medicine", body: """
        Medicines such as Mounjaro (tirzepatide), Wegovy and Ozempic (semaglutide) reduce appetite. That makes losing weight easier, but it also makes it easy to eat too little protein and lose muscle.

        ## What helps
        - **Protein first** at every meal, before you feel full.
        - **Smaller, more regular meals** if big ones make you feel sick.
        - **Fibre and water** help with constipation, a common side effect.
        - **Strength training** two or three times a week to protect muscle.
        - **Don't go too low.** If you're far under your calories most days, talk to your prescriber.

        Always follow your prescriber's advice about doses and side effects. This app is not medical advice.
        """),
        Article(id: "glp1-after", title: "After GLP-1: keeping it off", icon: "arrow.triangle.2.circlepath", topic: "GLP-1 medicine", body: """
        When the medicine stops or the dose comes down, appetite usually comes back. Many people regain weight if nothing else has changed.

        ## Plan for it
        - Use the time on the medicine to **build habits**: logging, protein, fibre, steps, strength training.
        - Before stopping, switch to the **Maintain** plan so you learn what maintenance eating looks like.
        - Expect to feel hungrier, and keep higher-protein, higher-fibre foods in the house.
        - Keep weighing in. Spotting a 3 lb drift early is much easier than undoing a stone.

        Talk to your prescriber about how and when to come off the medicine.
        """),
        Article(id: "maintain", title: "Staying at your goal", icon: "equal.circle", topic: "Keeping it off", body: """
        Losing the weight is half the job; keeping it off is the other half. The **Maintain** plan sets your calories at maintenance and gives you a band of 3 lb either side of your goal.

        - **Inside the band:** carry on.
        - **Above the band:** cut back a little for a week or two, or add steps.
        - **Below the band:** eat a bit more.

        Keep weighing in and logging most days, at least at first. Habits that got you here keep you here.
        """),
        Article(id: "water", title: "Water", icon: "drop", topic: "Keeping it off", body: """
        Your water target is about 30 ml per kg of body weight, between 1.5 and 3 litres. Tea, coffee and other drinks count; so does the water in food.

        Thirst can feel like hunger, so a glass of water before meals can help. Drink more in hot weather, when exercising, when eating more fibre, and on GLP-1 medicine.

        Log it with the +250 and +500 buttons on Today.
        """),
    ]
}

struct LearnView: View {
    @State private var search = ""

    private var filtered: [Learn.Article] {
        search.isEmpty ? Learn.articles : Learn.articles.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.body.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Tip of the day", systemImage: "lightbulb").font(.caption.weight(.bold)).foregroundStyle(Color.brand)
                    Text(Learn.tip(for: Parse.isoString(Date())))
                }
            }
            ForEach(Learn.topics, id: \.self) { topic in
                let items = filtered.filter { $0.topic == topic }
                if !items.isEmpty {
                    Section(topic) {
                        ForEach(items) { a in
                            NavigationLink { ArticleView(article: a) } label: { Label(a.title, systemImage: a.icon) }
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    List { ForEach(Learn.tips, id: \.self) { Text($0) } }.navigationTitle("All tips")
                } label: { Label("All tips", systemImage: "list.bullet") }
            } footer: {
                Text("General information to help you build healthy habits. It isn't medical advice: talk to your GP or prescriber about medicines and health conditions.")
            }
        }
        .searchable(text: $search)
        .navigationTitle("Learn")
    }
}

struct ArticleView: View {
    let article: Learn.Article

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(article.title, systemImage: article.icon).font(.title2.weight(.bold)).foregroundStyle(Color.brand)
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                    if b.hasPrefix("## ") {
                        Text(String(b.dropFirst(3))).font(.headline).padding(.top, 6)
                    } else if b.hasPrefix("- ") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(b.split(separator: "\n").map(String.init), id: \.self) { line in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•").foregroundStyle(Color.brand)
                                    Text(LocalizedStringKey(String(line.dropFirst(2))))
                                }
                            }
                        }
                    } else {
                        Text(LocalizedStringKey(b))
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.brandBackground)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Paragraphs, headings and bullet groups.
    private var blocks: [String] {
        var out: [String] = []
        for para in article.body.components(separatedBy: "\n\n") {
            let lines = para.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            var bullets: [String] = []
            for l in lines {
                if l.hasPrefix("- ") { bullets.append(l); continue }
                if !bullets.isEmpty { out.append(bullets.joined(separator: "\n")); bullets = [] }
                out.append(l)
            }
            if !bullets.isEmpty { out.append(bullets.joined(separator: "\n")) }
        }
        return out.filter { !$0.isEmpty }
    }
}
