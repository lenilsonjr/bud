import Foundation

/// The emoji the picker offers and finds: a few hundred common ones, each with its name and a
/// few words to search by, in the groups the grid shows. Any other emoji can still be typed or
/// pasted into the search field.
public enum EmojiTable {
    public struct Entry: Equatable, Sendable {
        public let emoji: String
        public let name: String
        public let keywords: [String]
        public let group: String
    }

    /// The groups in the order the grid draws them.
    public static let groups = ["Objects", "Places", "Nature", "Food", "Activities", "People", "Symbols"]

    /// Every entry, in the grid's order.
    public static let entries: [Entry] = {
        var out: [Entry] = []
        var group = groups[0]
        for line in table.split(separator: "\n") {
            if line.hasPrefix("# ") {
                group = String(line.dropFirst(2))
                continue
            }
            let fields = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3 else { continue }
            out.append(Entry(emoji: fields[0], name: fields[1], keywords: fields[2].split(separator: " ").map(String.init), group: group))
        }
        return out
    }()

    /// The entries of each group, in the grid's order, worked out once.
    public static let byGroup: [Group] = groups.map { group in
        Group(group: group, entries: entries.filter { $0.group == group })
    }

    public struct Group: Identifiable, Sendable {
        public let group: String
        public let entries: [Entry]
        public var id: String { group }
    }

    private static let byEmoji: [String: Entry] = Dictionary(entries.map { ($0.emoji, $0) }, uniquingKeysWith: { first, _ in first })

    /// The table's entry for an emoji, or one named by the emoji itself when the table lacks it,
    /// as a recent one pasted in.
    public static func entry(_ emoji: String) -> Entry {
        byEmoji[emoji] ?? Entry(emoji: emoji, name: emoji, keywords: [], group: "")
    }

    /// The entries whose name or keywords hold every word of `query`, names that start with it
    /// first. An empty query finds nothing; the picker shows the whole grid then.
    public static func search(_ query: String) -> [Entry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let found = entries.filter { entry in
            let haystack = [entry.name.lowercased()] + entry.keywords
            return words.allSatisfy { word in haystack.contains { $0.contains(word) } }
        }
        let first = words[0]
        let leading = found.filter { $0.name.lowercased().hasPrefix(first) }
        return leading + found.filter { !$0.name.lowercased().hasPrefix(first) }
    }

    /// The emoji Return picks for `query`: the first one found, or the query itself when it is
    /// one emoji typed or pasted.
    public static func pick(for query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if BudEmoji.isOne(trimmed) { return trimmed }
        return search(trimmed).first?.emoji
    }

    // One line an emoji: the emoji, its name, and the words it is found by. `# ` starts a group.
    private static let table = """
    # Objects
    📁|folder|file directory documents
    📂|open folder|file directory
    🗂️|card index dividers|files organize tabs
    📚|books|library read study reading
    📖|open book|read reading
    📓|notebook|notes journal
    📝|memo|note write writing pencil
    📄|page|document paper
    📋|clipboard|list checklist
    📌|pushpin|pin
    📎|paperclip|attach attachment
    ✏️|pencil|write draw
    🖊️|pen|write sign
    ✂️|scissors|cut
    📐|triangular ruler|design measure
    📏|ruler|measure
    🧾|receipt|bill invoice tax taxes accounting
    💼|briefcase|work job business office
    🗃️|card file box|archive files
    🗄️|file cabinet|archive storage
    🗑️|wastebasket|trash bin delete
    📦|package|box shipping delivery
    📮|postbox|mail letter
    📬|mailbox|mail inbox letter
    ✉️|envelope|mail email letter
    📧|email|mail inbox
    📅|calendar|date schedule
    📆|tear-off calendar|date schedule
    🗓️|spiral calendar|date schedule plan
    ⏰|alarm clock|time wake
    ⏳|hourglass|time wait
    ⌛️|hourglass done|time
    🔑|key|password lock security
    🔒|locked|lock security private
    🔓|unlocked|lock open
    🔐|locked with key|security
    🔧|wrench|tool fix repair
    🔨|hammer|tool build
    🛠️|hammer and wrench|tools build fix
    ⚙️|gear|settings cog
    🧰|toolbox|tools repair
    🧲|magnet|attract
    🔬|microscope|science lab research
    🔭|telescope|science space
    🧪|test tube|science lab experiment
    🧬|dna|science biology
    💡|light bulb|idea think
    🔦|flashlight|light torch
    🕯️|candle|light
    💻|laptop|computer work code
    🖥️|desktop computer|computer screen
    ⌨️|keyboard|type computer
    🖱️|computer mouse|click
    📱|mobile phone|phone iphone
    ☎️|telephone|phone call
    📷|camera|photo photography
    🎥|movie camera|film video
    📺|television|tv watch
    📻|radio|music
    🎧|headphone|music audio podcast
    🎙️|studio microphone|podcast audio record
    🔋|battery|power energy
    🔌|electric plug|power
    💾|floppy disk|save
    💿|optical disk|cd music
    🖨️|printer|print
    🧭|compass|direction navigation explore
    🗺️|world map|travel map
    🪴|potted plant|plant home
    🛋️|couch and lamp|home living
    🛏️|bed|sleep rest
    🚪|door|home
    🪑|chair|seat
    🧹|broom|clean cleaning chores
    🧺|basket|laundry
    🧼|soap|clean wash
    🪣|bucket|clean
    💰|money bag|money finance savings
    💵|dollar banknote|money cash
    💳|credit card|money payment bank
    🪙|coin|money
    🏦|bank|money finance
    📈|chart increasing|growth stats trend up
    📉|chart decreasing|down stats trend
    📊|bar chart|stats data report
    🧮|abacus|count math
    🎁|wrapped gift|present birthday gift
    🎈|balloon|party celebration
    🎉|party popper|celebration party
    🏷️|label|tag price
    🔖|bookmark|save mark
    📣|megaphone|announce marketing
    📢|loudspeaker|announce
    🔔|bell|notification alert
    🧳|luggage|travel trip
    👓|glasses|read eyes
    🕶️|sunglasses|cool summer
    👕|t-shirt|clothes shirt
    👗|dress|clothes
    👟|running shoe|sneaker shoe run
    🎒|backpack|school bag
    👜|handbag|bag
    💊|pill|medicine health
    🩺|stethoscope|doctor health medical
    🩹|adhesive bandage|health hurt
    🧯|fire extinguisher|safety
    🪜|ladder|climb
    🧵|thread|sew craft
    🧶|yarn|knit craft
    🪡|sewing needle|sew craft
    🔍|magnifying glass|search find
    🗝️|old key|key
    ⚖️|balance scale|law justice legal
    🏛️|classical building|government museum architecture
    # Places
    🏠|house|home
    🏡|house with garden|home garden
    🏢|office building|work office company
    🏗️|building construction|build construction
    🏭|factory|industry
    🏥|hospital|health doctor
    🏫|school|education study
    🏪|convenience store|shop
    🏬|department store|shop shopping
    🏨|hotel|travel
    ⛪️|church|religion
    🏰|castle|history
    🗽|statue of liberty|travel
    🏖️|beach with umbrella|holiday vacation summer
    🏝️|desert island|vacation island
    🏔️|snow-capped mountain|mountain hike
    ⛰️|mountain|hike outdoors
    🏕️|camping|outdoors tent
    🌋|volcano|mountain
    🗻|mount fuji|mountain japan
    🌆|cityscape at dusk|city
    🌃|night with stars|city night
    🌉|bridge at night|city
    🚗|car|drive auto
    🚕|taxi|car ride
    🚌|bus|transit
    🚆|train|travel transit rail
    🚲|bicycle|bike cycle ride
    🛵|motor scooter|scooter
    ✈️|airplane|flight travel plane
    🚀|rocket|launch space startup ship
    🛸|flying saucer|space ufo
    🚢|ship|boat cruise
    ⛵️|sailboat|boat sail
    ⚓️|anchor|boat ship
    ⛽️|fuel pump|gas car
    🚦|traffic light|road
    🌍|globe showing europe-africa|world earth globe
    🌎|globe showing americas|world earth globe
    🌏|globe showing asia-australia|world earth globe
    # Nature
    🌱|seedling|plant grow sprout new
    🌿|herb|plant leaf green
    ☘️|shamrock|plant luck
    🍀|four leaf clover|luck plant
    🍃|leaf fluttering in wind|leaf wind
    🍂|fallen leaf|autumn fall
    🍁|maple leaf|autumn fall canada
    🌳|deciduous tree|tree nature
    🌲|evergreen tree|tree forest
    🌴|palm tree|tree beach tropical
    🌵|cactus|desert plant
    🌻|sunflower|flower summer
    🌷|tulip|flower spring
    🌹|rose|flower love
    🌸|cherry blossom|flower spring
    🌼|blossom|flower
    💐|bouquet|flowers gift
    🍄|mushroom|fungus
    🌾|sheaf of rice|grain farm
    🪵|wood|log timber
    🪨|rock|stone
    🌊|water wave|ocean sea surf
    💧|droplet|water
    🔥|fire|hot flame lit
    ⚡️|high voltage|lightning electric power energy fast
    ❄️|snowflake|cold winter snow
    ☀️|sun|sunny weather summer
    🌤️|sun behind small cloud|weather
    ☁️|cloud|weather
    🌧️|cloud with rain|weather rain
    ⛈️|cloud with lightning and rain|storm weather
    🌈|rainbow|weather color
    🌙|crescent moon|night moon sleep
    ⭐️|star|favorite
    🌟|glowing star|star shine
    ✨|sparkles|magic shine new
    🌕|full moon|moon night
    🪐|ringed planet|space saturn
    🐶|dog face|dog pet puppy
    🐱|cat face|cat pet kitten
    🐭|mouse face|mouse
    🐰|rabbit face|bunny rabbit
    🦊|fox|animal
    🐻|bear|animal
    🐼|panda|animal
    🐨|koala|animal
    🐯|tiger face|animal
    🦁|lion|animal
    🐮|cow face|animal farm
    🐷|pig face|animal farm
    🐸|frog|animal
    🐵|monkey face|animal
    🐔|chicken|animal farm
    🐧|penguin|animal bird
    🐦|bird|animal
    🦉|owl|bird night wise
    🦋|butterfly|insect pretty
    🐝|honeybee|bee insect busy
    🐞|lady beetle|ladybug insect
    🐢|turtle|slow animal
    🐍|snake|animal
    🐙|octopus|animal sea
    🐠|tropical fish|fish sea
    🐳|spouting whale|whale sea
    🐬|dolphin|sea animal
    🦄|unicorn|magic
    🐴|horse face|animal
    🐾|paw prints|pet animal
    # Food
    🍎|red apple|fruit
    🍊|tangerine|orange fruit
    🍋|lemon|fruit
    🍌|banana|fruit
    🍉|watermelon|fruit summer
    🍇|grapes|fruit
    🍓|strawberry|fruit
    🍒|cherries|fruit
    🍑|peach|fruit
    🥑|avocado|fruit
    🥕|carrot|vegetable
    🌽|ear of corn|vegetable
    🥦|broccoli|vegetable
    🍅|tomato|vegetable
    🍞|bread|bakery
    🥐|croissant|bakery breakfast
    🧀|cheese wedge|cheese
    🥚|egg|breakfast
    🍳|cooking|cook kitchen breakfast recipe
    🥗|green salad|salad healthy
    🍕|pizza|food
    🍔|hamburger|burger food
    🌮|taco|food mexican
    🍝|spaghetti|pasta food
    🍜|steaming bowl|noodles ramen soup
    🍣|sushi|food japanese
    🍰|shortcake|cake dessert
    🎂|birthday cake|birthday cake party
    🍪|cookie|dessert
    🍫|chocolate bar|chocolate dessert
    🍩|doughnut|donut dessert
    🍦|soft ice cream|dessert summer
    ☕️|hot beverage|coffee tea cafe
    🍵|teacup without handle|tea
    🧃|beverage box|juice
    🍷|wine glass|wine drink
    🍺|beer mug|beer drink
    🍸|cocktail glass|drink cocktail
    🥂|clinking glasses|cheers celebrate
    🍽️|fork and knife with plate|dinner meal restaurant
    🧂|salt|cook
    # Activities
    ⚽️|soccer ball|football sport
    🏀|basketball|sport
    🏈|american football|sport
    ⚾️|baseball|sport
    🎾|tennis|sport
    🏐|volleyball|sport
    🏓|ping pong|sport table tennis
    🏸|badminton|sport
    ⛳️|flag in hole|golf sport
    🥊|boxing glove|sport fight
    🥋|martial arts uniform|sport karate judo
    🎿|skis|ski sport winter
    🏂|snowboarder|snow sport winter
    🏊|person swimming|swim sport
    🚴|person biking|bike cycle sport
    🏃|person running|run exercise sport
    🧘|person in lotus position|yoga meditate calm
    🏋️|person lifting weights|gym exercise fitness
    🤸|person cartwheeling|exercise gym
    🧗|person climbing|climb sport
    🏆|trophy|win award prize
    🥇|1st place medal|gold winner
    🎯|bullseye|goal target aim focus
    🎮|video game|game play controller
    🕹️|joystick|game play
    🎲|game die|dice game
    ♟️|chess pawn|chess game strategy
    🧩|puzzle piece|puzzle game
    🃏|joker|cards game
    🎨|artist palette|art paint design
    🖌️|paintbrush|art paint
    🖍️|crayon|draw art
    🎭|performing arts|theater drama
    🎬|clapper board|film movie video
    🎤|microphone|sing karaoke
    🎵|musical note|music song
    🎶|musical notes|music song
    🎸|guitar|music
    🎹|musical keyboard|piano music
    🥁|drum|music
    🎻|violin|music
    🎺|trumpet|music
    🎫|ticket|event show
    🎪|circus tent|event
    🎟️|admission tickets|event show
    🧗‍♀️|woman climbing|climb sport
    🎣|fishing pole|fish hobby
    🪁|kite|fly play
    🛹|skateboard|skate
    🏄|person surfing|surf sea
    # People
    👶|baby|child kid family
    🧒|child|kid family
    👪|family|home kids
    👫|woman and man holding hands|couple
    👥|busts in silhouette|team people group
    👤|bust in silhouette|person user
    🧑‍💻|technologist|developer code computer
    🧑‍🍳|cook|chef kitchen
    🧑‍🎓|student|school graduate
    🧑‍🏫|teacher|school education
    🧑‍⚕️|health worker|doctor nurse
    🧑‍🔬|scientist|science lab
    🧑‍🎨|artist|art paint
    🧑‍🌾|farmer|farm garden
    🧑‍🚀|astronaut|space
    👋|waving hand|hello hi bye
    👍|thumbs up|yes good like
    👏|clapping hands|applause well done
    🙌|raising hands|celebrate hooray
    🙏|folded hands|please thanks pray
    💪|flexed biceps|strong gym muscle health
    ✍️|writing hand|write writing sign
    🤝|handshake|deal agreement partner
    👀|eyes|look see watch
    🧠|brain|think mind smart
    ❤️‍🩹|mending heart|heal health
    🫀|anatomical heart|health heart
    😀|grinning face|happy smile
    😊|smiling face with smiling eyes|happy smile
    😎|smiling face with sunglasses|cool
    🤔|thinking face|think hmm
    😴|sleeping face|sleep tired
    🥳|partying face|party celebrate
    😅|grinning face with sweat|phew
    🤓|nerd face|geek smart
    😇|smiling face with halo|angel
    🤖|robot|bot ai machine
    👻|ghost|spooky halloween
    👽|alien|space
    # Symbols
    ❤️|red heart|love
    🧡|orange heart|love
    💛|yellow heart|love
    💚|green heart|love
    💙|blue heart|love
    💜|purple heart|love
    🖤|black heart|love
    🤍|white heart|love
    💯|hundred points|perfect score
    ✅|check mark button|done yes complete
    ☑️|check box with check|done task
    ❌|cross mark|no wrong
    ❗️|red exclamation mark|important alert
    ❓|red question mark|question help
    ⚠️|warning|caution alert
    🚫|prohibited|no forbidden
    ♻️|recycling symbol|recycle green
    🔴|red circle|red dot
    🟠|orange circle|orange dot
    🟡|yellow circle|yellow dot
    🟢|green circle|green dot
    🔵|blue circle|blue dot
    🟣|purple circle|purple dot
    ⚫️|black circle|black dot
    ⚪️|white circle|white dot
    🟥|red square|red
    🟩|green square|green
    🟦|blue square|blue
    🔺|red triangle pointed up|up
    🔷|large blue diamond|diamond
    💎|gem stone|diamond jewel
    🔗|link|chain url
    ♾️|infinity|forever
    ☮️|peace symbol|peace
    ☯️|yin yang|balance
    🔄|counterclockwise arrows button|repeat sync refresh
    🔁|repeat button|repeat loop
    ➕|plus|add
    ➖|minus|subtract
    💤|zzz|sleep
    💬|speech balloon|chat message talk
    💭|thought balloon|think idea
    🗨️|left speech bubble|chat
    🆕|new button|new
    🆗|ok button|ok
    🆒|cool button|cool
    🏁|chequered flag|finish race
    🚩|triangular flag|flag
    🏳️|white flag|flag
    """
}

/// The last twelve emoji chosen in the picker, newest first, kept in the person's defaults
/// under a small key of its own.
public struct RecentEmoji {
    public static let key = "recentEmoji"
    public static let limit = 12

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The emoji, newest first.
    public var list: [String] {
        (defaults.stringArray(forKey: Self.key) ?? []).filter(BudEmoji.isOne)
    }

    /// Puts `emoji` first, once, and drops what falls past the limit.
    public func note(_ emoji: String) {
        defaults.set(Self.noting(emoji, in: list), forKey: Self.key)
    }

    /// The list with `emoji` first, once, and no more than the limit; anything that is not one
    /// emoji leaves it as it was.
    public static func noting(_ emoji: String, in list: [String]) -> [String] {
        guard BudEmoji.isOne(emoji) else { return list }
        return Array(([emoji] + list.filter { $0 != emoji }).prefix(limit))
    }
}
