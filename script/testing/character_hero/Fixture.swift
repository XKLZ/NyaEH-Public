import AppKit
import GRDB
@testable import NyaEHCore

/// Entirely synthetic data, created only after TestRuntime validated this session's identity.
enum HeroFixture {
    static let atlas: Int64 = 201
    static let harbor: Int64 = 202
    static let solo: Int64 = 203
    static let crew: Int64 = 204
    static let crewMembers = (501...520).map(Int64.init)
    static let a: Int64 = 101
    static let b: Int64 = 102
    static let c: Int64 = 103
    static let longName = "北境观测站的海岸绘图师阿澪"
    static let atlasName = "北境群岛图志"
    static let longGroupName = "aurora cartography and illustration society"
    private static let atlasGroups = [
        "beacon", "blue sail", "cairn", "cobalt", "driftwood", "fjord", "gannet",
        "islet studio", "kite", "lantern", "north wind", "oar", "petrel", "spring tide"
    ]

    @MainActor
    static func make(runtime: TestRuntime, seed: Bool, probe: String) throws -> (NyaEHAppModel, DatabaseQueue) {
        let db = try DatabaseQueue(path: runtime.dataRoot.appending(path: "NyaEH.sqlite").path)
        try DatabaseMigrator.nyaeh.migrate(db)
        let books = SQLiteLibraryBookRepository(dbQueue: db)
        let tagRepo = SQLiteTagRepository(dbQueue: db)
        let relations = SQLiteWorkCharacterRepository(dbQueue: db)
        if seed {
            try populate(runtime: runtime, db: db, books: books, tagRepo: tagRepo, relations: relations,
                         probe: probe)
        }
        let versions = SQLiteVersionGroupRepository(dbQueue: db)
        let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
            tagRepository: tagRepo, searchRepository: SQLiteLibrarySearchRepository(dbQueue: db),
            collectionRepository: SQLiteCollectionRepository(dbQueue: db),
            versionGroupRepository: versions, versionGroupMutationRepository: versions,
            workCharacterRepository: relations, workDetailRepository: SQLiteWorkDetailRepository(dbQueue: db),
            tagVisualProfileRepository: SQLiteTagVisualProfileRepository(dbQueue: db),
            tagVisualAssetService: TagVisualAssetService(appDataRoot: runtime.dataRoot), tagTranslationUpdateService: nil, coverCache: nil)
        return (NyaEHAppModel(catalog: CatalogStore(service: service)), db)
    }

    @MainActor
    private static func populate(runtime: TestRuntime, db: DatabaseQueue, books: SQLiteLibraryBookRepository,
                                 tagRepo: SQLiteTagRepository, relations: SQLiteWorkCharacterRepository,
                                 probe: String) throws {
        let denseCreatorGroups = ["topic-creators", "creator-topics"].contains(probe)
        let assets = runtime.dataRoot.appending(path: "TagAssets/CharacterHero")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        var tags: [(Int64, String, String, String)] = [
            (atlas, "parody", "atlas", atlasName), (harbor, "parody", "harbor", "海港手记"),
            (solo, "parody", "solo", "独奏"), (a, "character", "marin", longName),
            (b, "character", "rune", "凛"), (c, "character", "sora", "空"),
            (104, "character", "aki", "秋"), (105, "character", "guest", "旅人")
        ]
        tags.append((crew, "parody", "crew", "远洋船员录"))
        if denseCreatorGroups { tags.append((521, "artist", "birch", "Birch · 白桦")) }
        for id in crewMembers {
            tags.append((id, "character", "sailor-\(id)", "船员\(id)"))
        }
        try db.write { db in
            for (id, namespace, name, translation) in tags {
                try db.execute(sql: "INSERT INTO tags(id,namespace,name,raw_value,created_at,updated_at) VALUES(?,?,?,?,1,1)",
                               arguments: [id, namespace, name, namespace + ":" + name])
                try db.execute(sql: "INSERT INTO tag_translations(tag_id,language_code,translated_name,intro) VALUES(?,'zh-Hans',?,?)",
                               arguments: [id, translation, name == "marin" ? "沿着潮汐记录群岛的颜色与航线。" : "在海港收集远航归来的故事。"])
            }
            for (id, path) in [(a, "marin.png"), (b, "rune.png")] {
                try db.execute(sql: "INSERT INTO tag_visual_profiles(tag_id,foreground_asset_path,created_at,updated_at) VALUES(?,?,1,1)",
                               arguments: [id, "TagAssets/CharacterHero/" + path])
            }
            try db.execute(sql: "INSERT INTO tag_visual_profiles(tag_id,foreground_asset_path,background_asset_path,created_at,updated_at) VALUES(?,?,?,1,1)",
                           arguments: [atlas, "TagAssets/CharacterHero/logo.png", "TagAssets/CharacterHero/islands.png"])
        }
        try drawWork(in: assets)
        try drawPortrait(red: false, to: assets.appending(path: "marin.png"))
        try drawPortrait(red: true, to: assets.appending(path: "rune.png"))
        let names = Dictionary(uniqueKeysWithValues: tags.map { ($0.0, $0.2) })
        let members: [(Int64, Int64?)] = Array(repeating: (a, atlas), count: 13)
            + [(a, harbor), (b, atlas), (b, atlas), (b, harbor), (c, atlas), (104, solo), (105, nil)]
        var covers: [URL] = []
        for i in 0..<4 {
            let url = assets.appending(path: "cover-\(i).png")
            try drawCover(i, to: url)
            covers.append(url)
        }
        for (index, member) in members.enumerated() {
            let character = names[member.0]!
            var tokens = ["character:" + character]
            if let work = member.1 { tokens.append("parody:" + names[work]!) }
            if index == 0 { tokens += ["artist:alba", "group:atlas press"] }
            if index == 14 { tokens += ["artist:birch", "group:atlas press"] }
            // A creator search from Atlas must find this Harbor edition too.
            if denseCreatorGroups && index == 13 { tokens += ["artist:birch", "group:" + longGroupName] }
            if probe == "creator-topics", (1...12).contains(index) {
                tokens += ["artist:folio maker", "group:folio press", String(format: "parody:folio %02d", index)]
            }
            if probe == "creator-topics" && index == 19 { tokens += ["artist:lone pen", "group:lone press"] }
            let tagJSON = String(decoding: try JSONEncoder().encode(tokens), as: UTF8.self)
            let source = runtime.sourceRoot.appending(path: "QA-\(index + 1).cbz")
            try TestRuntime.validateSourceFile(source)
            let book = try books.insert(LibraryBook(title: String(format: "%@ %02d", character, index + 1),
                coverPath: covers[index % covers.count].path, hash: String(format: "%040x", index + 1),
                filepath: source.path, fileCount: 2, date: Int64(9000 - index), tags: tagJSON))
            try tagRepo.rebuildTags(forBookID: book.databaseID!, tagsJSON: tagJSON)
        }
        for number in 21...36 {
            let source = runtime.sourceRoot.appending(path: "QA-\(number).cbz")
            try TestRuntime.validateSourceFile(source)
            var tags = number == 36 ? ["parody:atlas"] : ["parody:atlas", "character:marin", "character:rune"]
            if probe == "creator-topics" && number == 36 { tags.append("group:lone press") }
            if denseCreatorGroups && number < 35 {
                tags += ["group:" + longGroupName, "group:" + atlasGroups[number - 21]]
                if number < 31 { tags.append("group:atlas press") }
            }
            let json = String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
            let book = try books.insert(LibraryBook(title: "Atlas \(number)", coverPath: covers[number % 4].path,
                hash: String(format: "%040x", number), filepath: source.path, fileCount: 2,
                date: Int64(9000 - number), tags: json))
            try tagRepo.rebuildTags(forBookID: book.databaseID!, tagsJSON: json)
        }
        let source = runtime.sourceRoot.appending(path: "QA-37.cbz")
        try TestRuntime.validateSourceFile(source)
        let troupeTags = ["parody:crew"] + crewMembers.map { "character:sailor-\($0)" }
        let json = String(decoding: try JSONEncoder().encode(troupeTags), as: UTF8.self)
        let book = try books.insert(LibraryBook(title: "Crew Log", coverPath: covers[0].path,
            hash: String(format: "%040x", 37), filepath: source.path, fileCount: 2, date: 8000, tags: json))
        try tagRepo.rebuildTags(forBookID: book.databaseID!, tagsJSON: json)
        _ = try relations.rebuildIndex()
    }

    private static func drawWork(in folder: URL) throws {
        try png(size: CGSize(width: 420, height: 125), to: folder.appending(path: "logo.png")) { _ in
            ("✦ 北境群岛图志" as NSString).draw(at: .init(x: 8, y: 22), withAttributes: [
                .font: NSFont.systemFont(ofSize: 56, weight: .bold), .foregroundColor: NSColor.systemTeal])
        }
        try png(size: CGSize(width: 800, height: 400), to: folder.appending(path: "islands.png")) { rect in
            NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: rect, angle: 75)
            for i in 0..<5 {
                NSColor.white.withAlphaComponent(0.15).setFill()
                NSBezierPath(ovalIn: CGRect(x: 520 - i * 70, y: 75 + i * 70, width: 460, height: 140)).fill()
            }
        }
    }

    private static func png(size: CGSize, to url: URL, draw: @escaping (CGRect) -> Void) throws {
        let image = NSImage(size: size, flipped: true) { rect in draw(rect); return true }
        guard let data = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        else { throw TestRuntime.failure("Unable to render synthetic artwork") }
        try data.write(to: url)
    }

    private static func drawPortrait(red: Bool, to url: URL) throws {
        try png(size: CGSize(width: 440, height: 640), to: url) { _ in
            func ellipse(_ rect: CGRect, _ color: NSColor) {
                color.setFill()
                NSBezierPath(ovalIn: rect).fill()
            }
            func shape(_ points: [CGPoint], _ color: NSColor) {
                let path = NSBezierPath()
                path.move(to: points[0])
                for point in points.dropFirst() { path.line(to: point) }
                path.close()
                color.setFill()
                path.fill()
            }
            let hair = NSColor(srgbRed: 0.15, green: 0.11, blue: 0.21, alpha: 1)
            let skin = NSColor(srgbRed: 0.98, green: 0.79, blue: 0.65, alpha: 1)
            let coat = red ? NSColor.systemRed : NSColor.systemTeal
            let trim = red ? NSColor.systemOrange : NSColor.systemMint
            ellipse(CGRect(x: 167, y: 65, width: 103, height: red ? 138 : 112), hair)
            ellipse(CGRect(x: 181, y: 83, width: 76, height: 85), skin)
            shape([.init(x:169,y:111), .init(x:183,y:76), .init(x:232,y:65), .init(x:265,y:105),
                   .init(x:239,y:99), .init(x:224,y:112), .init(x:215,y:102), .init(x:184,y:120)], hair)
            for x in [205, 237] { ellipse(CGRect(x:x,y:125,width:6,height:5), hair) }
            ellipse(CGRect(x:219,y:148,width:10,height:3), .systemBrown)
            shape([.init(x:192,y:161), .init(x:244,y:161), .init(x:280,y:185), .init(x:316,y:354),
                   .init(x:284,y:365), .init(x:257,y:277), .init(x:294,y:530), .init(x:138,y:530),
                   .init(x:176,y:275), .init(x:155,y:363), .init(x:123,y:350), .init(x:158,y:189)], coat)
            shape([.init(x:185,y:171), .init(x:216,y:195), .init(x:243,y:163), .init(x:259,y:176),
                   .init(x:210,y:303)], trim)
            shape([.init(x:173,y:292), .init(x:258,y:292), .init(x:264,y:310), .init(x:169,y:314)], hair)
            for x in stride(from: 155, through: 278, by: 20) {
                let line = NSBezierPath()
                line.move(to: .init(x: 215 + CGFloat(x - 215) * 0.45, y: 321))
                line.line(to: .init(x: x, y: 519))
                trim.setStroke()
                line.lineWidth = 2
                line.stroke()
            }
            for x in [170, 239] { ellipse(CGRect(x:x,y:523,width:28,height:35), hair) }
        }
    }

    private static func drawCover(_ i: Int, to url: URL) throws {
        try png(size: CGSize(width: 240, height: 342), to: url) { rect in
            let colors: [NSColor] = [.systemTeal, .systemIndigo, .systemOrange, .systemPink]
            colors[i].setFill()
            rect.fill()
            NSColor.white.withAlphaComponent(0.23).setFill()
            for n in 0..<4 {
                NSBezierPath(ovalIn: CGRect(x: 24 + n * 31, y: 38 + n * 53, width: 174, height: 130)).fill()
            }
            ("0\(i + 1)" as NSString).draw(at: .init(x: 22, y: 25), withAttributes:
                [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: NSColor.white])
        }
    }
}
