import Foundation

/// Little pictures of at most twelve by twelve pixels, for on the cards. Every letter is a colour. Some of them move.
nonisolated enum Icons {
    /// The paint box. The frog paints its own pictures with the same letters.
    static let paint: [Character: UInt32] = [
        "k": 0x0D1210, "w": 0xFFF7E0, "r": 0xFF4B3E, "c": 0xB3263A, "o": 0xFF8A2B, "y": 0xFFC23C, "l": 0xFFE38A, "g": 0x58C93B, "d": 0x24613A, "b": 0x2F4FA8, "s": 0x3D9BE9, "i": 0xBFE9F5,
        "a": 0x1F8A8A, "v": 0x7B3F8C, "p": 0xFF8FA3, "m": 0xD94F9B, "n": 0x8A5A34, "u": 0x4A3226, "t": 0xD8C9A6, "e": 0x8F9396, "x": 0x4C5258,
    ]
    static let paintNames = "k black, w white, r red, c dark red, o orange, y yellow, l light yellow, g green, d dark green, b blue, s light blue, i ice blue, a teal, v purple, p pink, m magenta, n brown, u dark brown, t sand, e grey, x dark grey"

    static var names: [String] { all.keys.sorted() }
    /// Other words for the same thing.
    private static let same = ["home": "house", "pin": "map", "location": "map", "flight": "plane", "travel": "plane", "euro": "money", "dollar": "money", "coin": "money", "shopping": "cart", "todo": "check", "done": "check", "time": "clock", "date": "calendar", "water": "drop", "email": "mail", "idea": "bulb", "energy": "bolt", "sport": "ball", "football": "ball", "gym": "weight", "sleep": "bed", "medicine": "pill", "birthday": "cake", "party": "cake", "love": "heart", "photo": "camera", "photos": "camera", "bicycle": "bike", "laptop": "computer", "mac": "computer", "temperature": "warm", "world": "globe", "work": "bag", "document": "file", "document text": "file", "settings": "gear", "news": "paper", "newspaper": "paper", "clear": "sun", "cloudy": "cloud", "partly cloudy": "partly", "rainy": "rain", "snowy": "snow", "thunder": "storm", "lightning": "bolt", "restaurant": "food", "lunch": "food", "dinner": "food", "tea": "coffee", "leaf": "plant", "game controller": "game", "award": "trophy", "goal": "flag", "alarm": "bell"]

    static func find(_ name: String) -> [[String]]? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        return all[n] ?? same[n].flatMap { all[$0] }
    }

    /// What the numbers of the weather services mean.
    static func sky(_ code: Int, isNight: Bool) -> (icon: String, words: String) {
        switch code {
        case 0: (isNight ? "moon" : "sun", isNight ? "clear" : "sunny")
        case 1: (isNight ? "moon" : "partly", isNight ? "mostly clear" : "mostly sunny")
        case 2: (isNight ? "cloud" : "partly", "partly cloudy")
        case 3: ("cloud", "cloudy")
        case 45, 48: ("fog", "foggy")
        case 51...57: ("rain", "drizzle")
        case 61, 80: ("rain", "light rain")
        case 63, 81: ("rain", "rain")
        case 65, 82: ("rain", "heavy rain")
        case 66, 67: ("rain", "freezing rain")
        case 71...77, 85, 86: ("snow", "snow")
        case 95...99: ("storm", "thunderstorm")
        default: ("cloud", "")
        }
    }

    private static let cloud = ["...wwww.....", "..wwwwwwww..", ".wwwwwwwwww.", "wwwwwwwwwwww", "wwwwwwwwwwww", ".iiiiiiiiii."]
    private static let dark = ["...eeee.....", "..eeeeeeee..", ".eeeeeeeeee.", "eeeeeeeeeeee", "eeeeeeeeeeee", ".xxxxxxxxxx."]

    private static let all: [String: [[String]]] = [
        // MARK: The sky
        "sun": [
            [".....yy.....", ".y...yy...y.", "..y......y..", "....yyyy....", "...ylllly...", "yy.ylllly.yy", "yy.ylllly.yy", "...ylllly...", "....yyyy....", "..y......y..", ".y...yy...y.", ".....yy....."],
            ["............", ".....yy.....", "..yy....yy..", "..y.yyyy.y..", "...ylllly...", ".y.ylllly.y.", ".y.ylllly.y.", "...ylllly...", "..y.yyyy.y..", "..yy....yy..", ".....yy.....", "............"],
        ],
        "moon": [
            ["....lll.....", "..lll.......", ".lll......w.", ".lll.....www", "lll.......w.", "lll.........", "lll.........", "llll......l.", ".llll...lll.", ".lllllllll..", "..lllllll...", "....lll....."],
            ["....lll.....", "..lll.......", ".lll........", ".lll......w.", "lll.........", "lll.........", "lll.....w...", "llll......l.", ".llll...lll.", ".lllllllll..", "..lllllll...", "....lll....."],
        ],
        "cloud": [["............", "............"] + cloud, ["............", "............"] + cloud.map { "." + $0.dropLast() }],
        "partly": [
            ["......y..y..", "............", "......yyyy.y", ".....yllll..", "...wwwlllly.", "..wwwwwllly.", ".wwwwwwwly.y", "wwwwwwwwww..", "wwwwwwwwwww.", ".iiiiiiiii.."],
            [".........y..", ".....y......", "......yyyy..", ".....ylllly.", "...wwwllllyy", "..wwwwwllly.", ".wwwwwwwly..", "wwwwwwwwww.y", "wwwwwwwwwww.", ".iiiiiiiii.."],
        ],
        "rain": [
            cloud + ["............", ".s...s...s..", ".s...s...s..", "...s...s....", "...s...s....", "............"],
            cloud + ["............", "...s...s....", ".s.s.s.s.s..", ".s...s...s..", "............", "...s...s...."],
            cloud + ["...s...s....", "...s...s....", "............", ".s...s...s..", ".s...s...s..", "............"],
        ],
        "storm": [
            dark + ["......yy....", ".....yy.....", "....yyyyy...", "......yy....", ".....yy.....", "....y......."],
            dark + ["............", ".s.......s..", ".s.......s..", "............", "...s...s....", "...s...s...."],
            dark + ["......ll....", ".....ll.....", "....lllll...", "......ll....", ".....ll.....", "....l......."],
        ],
        "snow": [
            cloud + ["............", ".w...w...w..", "............", "...w...w....", "............", ".w...w...w.."],
            cloud + ["...w...w....", "............", ".w...w...w..", "............", "...w...w....", "............"],
        ],
        "fog": [
            ["............", "..wwwwwww...", "............", "wwwwwwwwwww.", "............", ".iiiiiiiiiii", "............", "wwwwwwwww...", "............", "..iiiiiiii.."],
            ["............", "...wwwwwww..", "............", ".wwwwwwwwwww", "............", "iiiiiiiiiii.", "............", "..wwwwwwwww.", "............", ".iiiiiiii..."],
        ],
        "wind": [
            ["......www...", ".....w...w..", ".........w..", "wwwwwwwww...", "............", "iiiiiiiiii..", "..........i.", "wwwwww....i.", "......w.ii..", "......w.....", "....ww......"],
            ["......www...", ".....w...w..", ".........w..", "..wwwwwww...", "............", ".iiiiiiiii..", "..........i.", ".wwwww....i.", "......w.ii..", "......w.....", "....ww......"],
        ],
        "umbrella": [["......k.....", "....rrrr....", "..rrwwrrrr..", ".rrwwrrrrrr.", "rrrrrrrrrrrr", "r..rr.kr..rr", "......k.....", "......k.....", "......k.....", "...k..k.....", "...kkkk....."]],
        "warm": [["...www......", "..w...w.....", "..w.r.w.ww..", "..w.r.w.....", "..w.r.w.ww..", "..w.r.w.....", "..w.r.w.ww..", ".w.rrr.w....", "w.rrrrr.w...", "w.rrrrr.w...", ".w.rrr.w....", "..wwwww....."]],
        "drop": [[".....s......", ".....ss.....", "....sss.....", "....ssss....", "...sssss....", "..sssssss...", "..swsssss...", ".swssssssb..", ".swssssssb..", ".sswssssbb..", "..ssssbbb...", "...bbbb....."]],
        "sunrise": [["......o.....", ".....ooo....", "......o.....", "............", "....yyyy....", ".y.ylllly.y.", "...lllllly..", "..ylllllly..", "tttttttttttt", "............", "..tttttttt.."]],
        "sunset": [["......o.....", ".....ooo....", "............", "....oooo....", ".o.oyyyyo.o.", "...yyyyyyo..", "..oyyyyyyo..", "bbbbbbbbbbbb", "............", "..ssssssss..", "............", "....ssss...."]],
        "wave": [
            ["............", "...ww.......", "..wssw......", ".wsssss.....", "wssw.sss..ww", "ssss..ssssss", "ssssssssssss", "bsssssssbbss", "bbbbssbbbbbb", ".bbbbbbbbbb."],
            ["............", "....ww......", "...wssw.....", "..wsssss....", "w.ssw.sss..w", "sssss..sssss", "ssssssssssss", "ssbbssssssbb", "bbbbbbssbbbb", ".bbbbbbbbbb."],
        ],

        // MARK: Signs
        "heart": [["............", ".rrr...rrr..", "rwwrr.rrrrr.", "rwrrrrrrrrr.", "rrrrrrrrrrr.", "rrrrrrrrrrr.", ".rrrrrrrrr..", "..rrrrrrr...", "...rrrrr....", "....rrr.....", ".....r......"], ["............", "............", "..rr...rr...", ".rwrr.rrrr..", ".rrrrrrrrr..", ".rrrrrrrrr..", "..rrrrrrr...", "...rrrrr....", "....rrr.....", ".....r......"]],
        "star": [[".....yy.....", ".....yy.....", "....yyyy....", "....ylyy....", "yyyylyyyyyyy", ".yyylyyyyyy.", "..yyyyyyyy..", "...yyyyyy...", "...yyyyyy...", "..yyyyyyyy..", "..yyy..yyy..", ".yy......yy."]],
        "clock": [["...kkkkkk...", "..kwwwwwwk..", ".kwwwkwwwwk.", "kwwwwkwwwwwk", "kwwwwkwwwwwk", "kwwwwkwwwwwk", "kwwwwkkkkwwk", "kwwwwwwwwwwk", "kwwwwwwwwwwk", ".kwwwwwwwwk.", "..kwwwwwwk..", "...kkkkkk..."]],
        "calendar": [["..k.....k...", "rrkrrrrrkrr.", "rrkrrrrrkrr.", "rrrrrrrrrrr.", "wwwwwwwwwww.", "wkwkwkwkwww.", "wwwwwwwwwww.", "wkwkwrrwkww.", "wwwwwrrwwww.", "wkwkwkwkwww.", "wwwwwwwwwww.", "ttttttttttt."]],
        "bell": [[".....yy.....", "....yyyy....", "...ylyyyy...", "...ylyyyy...", "...ylyyyy...", "..yylyyyyy..", "..yyyyyyyy..", ".yyyyyyyyyy.", ".oooooooooo.", "............", ".....oo....."], ["......yy....", "....yyyyy...", "...ylyyyyy..", "...ylyyyyy..", "..yylyyyy...", "..yyyyyyyy..", ".yyyyyyyyy..", ".yyyyyyyyyy.", ".oooooooooo.", "............", "...oo......."]],
        "check": [["..........gg", ".........ggg", "........ggg.", ".......ggg..", "gg....ggg...", "ggg..ggg....", ".gggggg.....", "..gggg......", "...gg......."]],
        "cross": [["rr......rr", "rrr....rrr", ".rrr..rrr.", "..rrrrrr..", "...rrrr...", "...rrrr...", "..rrrrrr..", ".rrr..rrr.", "rrr....rrr", "rr......rr"]],
        "up": [[".....g.....", "....ggg....", "...ggggg...", "..ggggggg..", ".ggggggggg.", "ggggggggggg", "...ggggg...", "...ggggg...", "...ggggg...", "...ddddd..."]],
        "down": [["...rrrrr...", "...rrrrr...", "...rrrrr...", "...rrrrr...", "rrrrrrrrrrr", ".rrrrrrrrr.", "..rrrrrrr..", "...rrrrr...", "....rrr....", ".....c....."]],
        "flag": [["k...........", "krrrr.......", "krrrrrrrr...", "krrrrrrrrrr.", "krrrrrrrrrr.", "krrrrrrrrrr.", "k...rrrrrrr.", "k.......rrr.", "k...........", "k...........", "k..........."], ["k...........", "k.....rrrrr.", "krrrrrrrrrr.", "krrrrrrrrrr.", "krrrrrrrrrr.", "krrrrrrrrr..", "krrrrr......", "k...........", "k...........", "k...........", "k..........."]],
        "bolt": [["......yyy...", ".....yyy....", "....yyy.....", "...yyyyyy...", "..yyyyyy....", ".....yy.....", "....yy......", "...yy.......", "..yy........", ".y.........."]],
        "bulb": [["...yyyyy....", "..yllllyy...", ".yllyyyyyy..", ".ylyyyyyyy..", ".yyyyyyyyy..", ".yyyyyyyyy..", "..yyyyyyy...", "...yyyyy....", "...eeeee....", "...xxxxx....", "...eeeee....", "....xxx....."]],
        "gear": [["....eee....", ".ee.eee.ee.", ".eeeeeeeee.", "..eeeeeee..", "eeeexxxeeee", "eeex...xeee", "eeeexxxeeee", "..eeeeeee..", ".eeeeeeeee.", ".ee.eee.ee.", "....eee...."]],

        // MARK: Places and ways to get there
        "house": [[".....rr.....", "....rrrr.nn.", "...rrrrrrnn.", "..rrrrrrrrn.", ".rrrrrrrrrr.", "rrrrrrrrrrrr", ".wwwwwwwwww.", ".wsswwwnnww.", ".wsswwwnnww.", ".wwwwwwnnww.", ".wwwwwwnnww."]],
        "plane": [["....ww......", "....www.....", ".....www....", "ww....www...", "www...www...", "wwwwwwwwwww.", "wwwwwwwwwsww", ".iiiiiiiiii.", "......iii...", ".....iii....", "....iii.....", "....ii......"]],
        "train": [["..ssssssss..", ".ssssssssss.", ".swwwsswwws.", ".swwwsswwws.", ".swwwsswwws.", ".ssssssssss.", ".ssssssssss.", ".syysssssyy.", ".bbbbbbbbbb.", "..x......x..", ".xxxxxxxxxx.", "x..........x"]],
        "tram": [["....k..k....", ".....kk.....", ".yyyyyyyyyy.", ".wwwwwwwwww.", ".wiiwiiwiiw.", ".wiiwiiwiiw.", ".yyyyyyyyyy.", ".yyyyllyyyy.", ".yyyyllyyyy.", ".oooooooooo.", "..kk....kk.."]],
        "car": [["............", "...rrrrrr...", "..rwwrwwwr..", ".rwwwrwwwwr.", "rrrrrrrrrrrr", "rlrrrrrrrrcr", "rrrrrrrrrrrr", "cckkcccckkcc", "..kek..kek..", "...k....k..."]],
        "bike": [["............", "..kk....kk..", "...r.....r..", "...rrrrrr...", "..r.r..rr...", ".kkkr.rkkkk.", "k.r.kr.k.r.k", "k..rkrrk..rk", "k...k..k...k", ".kkk....kkk."]],
        "boat": [[".....k......", ".....kw.....", "....wkww....", "...wwkwww...", "..wwwkwwww..", ".wwwwkwwwww.", ".....k......", "nnnnnnnnnnnn", ".nnnnnnnnnn.", "..uuuuuuuu..", "s.ss.ss.ss.s"]],
        "map": [["...rrrrr....", "..rrrrrrr...", ".rrrwwwrrr..", ".rrwwwwwrr..", ".rrwwwwwrr..", ".rrrwwwrrr..", "..rrrrrrr...", "..rrrrrrr...", "...rrrrr....", "....rrr.....", ".....r......", "...ccccc...."]],
        "globe": [["....ssss....", "..ssggsgss..", ".sggggssggs.", ".sgggssssgs.", "ssggsssgggss", "sssgssggggss", "ssssssgggsss", "ssgsssgggsss", ".ggggssgsss.", ".sgggssssss.", "..bggsssbb..", "....bbbb...."]],
        "mountain": [["......w.....", ".....www....", "....wwwww...", "....ewewe...", "...eeeeeee..", "..eeexeeeee.", ".w.exxeeeee.", "wwwxxxeeeeee", "eexxxxxeeeee", "xxxxxxxxeeee"]],
        "bed": [["............", "n...........", "n...........", "nwww........", "nwwwsssssss.", "nwwssssssssn", "nnnnnnnnnnnn", "nuuuuuuuuuun", "n..........n"]],

        // MARK: Things
        "book": [["............", ".ccccc.cccc.", "cwwwwwcwwwwc", "cwttwwcwttwc", "cwwwwwcwwwwc", "cwtttwcwttwc", "cwwwwwcwwwwc", "cwttwwcwttwc", "cwwwwwcwwwwc", "cccccwcwcccc", "......c....."]],
        "paper": [["wwwwwwwwwww.", "wkkkkkkkkkw.", "wwwwwwwwwwwt", "wssswkkkkkwt", "wssswwwwwwwt", "wssswkkkkkwt", "wwwwwwwwwwwt", "wkkkkkkkkkwt", "wwwwwwwwwwwt", "wkkkkkkkwwwt", "wwwwwwwwwwtt"]],
        "pencil": [["........pp..", ".......pppp.", "......eepppp", ".....yyeepp.", "....yyyyee..", "...yyyyyy...", "..yyyyyy....", ".tyyyyy.....", ".ttyyy......", "tttty.......", "kttt........", "kk.........."]],
        "file": [["wwwwwwww....", "wwwwwwwtt...", "wkkkkwwttt..", "wwwwwwwwww..", "wkkkkkkkww..", "wwwwwwwwww..", "wkkkkkkkww..", "wwwwwwwwww..", "wkkkkkwwww..", "wwwwwwwwww..", "tttttttttt.."]],
        "folder": [["............", "ooooo.......", "oyyyyoooooo.", "oyyyyyyyyyyo", "oyyyyyyyyyyo", "oyyyyyyyyyyo", "oyyyyyyyyyyo", "oyyyyyyyyyyo", "oooooooooooo"]],
        "mail": [["............", "wwwwwwwwwwww", "wtwwwwwwwwtw", "wwtwwwwwwtww", "wwwtwwwwtwww", "wwwwtwwtwwww", "wwwwwrrwwwww", "wwwwwwwwwwww", "wwwwwwwwwwww", "tttttttttttt"]],
        "phone": [["..xxxxxxx...", ".xxxxxxxxx..", ".xsssssssx..", ".xswsssssx..", ".xsssssssx..", ".xsssssssx..", ".xsssssssx..", ".xsssssssx..", ".xxxxxxxxx..", ".xxxxwxxxx..", "..xxxxxxx..."]],
        "computer": [["............", ".xxxxxxxxxx.", ".xggggggggx.", ".xgkkggggkx.", ".xggggggggx.", ".xgkkkkgggx.", ".xggggggggx.", ".xxxxxxxxxx.", "eeeeeeeeeeee", ".eeeeeeeeee."]],
        "camera": [["............", "...xxxx.....", "xxxxxxxxxxxx", "xrxxwwwwxxxx", "eexwssssweee", "eewssiissswe", "eewssissssew", "eewssssssewe", "eeewssssweee", "eeeewwwweeee", "xxxxxxxxxxxx"]],
        "music": [["....mmmmmmm.", "....mmmmmmm.", "....m.....m.", "....m.....m.", "....m.....m.", "....m.....m.", ".mmmm..mmmm.", "mmmmm.mmmmm.", "mmmmm.mmmmm.", ".mmm...mmm.."]],
        "game": [["............", "............", ".vvvvvvvvvv.", "vvvvvvvvvvvv", "vvwvvvvvvrvv", "vwwwvvvvyvgv", "vvwvvvvvvsvv", "vvvvvvvvvvvv", "vvvvv..vvvvv", ".vvv....vvv."]],
        "bag": [["....uuuu....", "...u....u...", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "uuuuuyyuuuuu", "nnnnnyynnnnn", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "uuuuuuuuuuuu"]],
        "cart": [["............", "ee..........", "..e.........", "..eeeeeeeee.", "..ereyegese.", "..ereyegese.", "...eeeeeeee.", "...e........", "...eeeeeee..", "...kk...kk..", "...kk...kk.."]],
        "gift": [["...yy..yy...", "..y..yy..y..", "...yyyyyy...", "rrrrryyrrrrr", "rrrrryyrrrrr", "............", ".rrrryyrrrr.", ".rrrryyrrrr.", ".rrrryyrrrr.", ".rrrryyrrrr.", ".ccccoocccc."]],
        "box": [["............", "..tttttttt..", ".tttttttttt.", "nnnnnwwnnnnn", "nnnnnwwnnnnn", "nnnnnwwnnnnn", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "uuuuuuuuuuuu"]],
        "money": [["...yyyyyy...", "..yllllllo..", ".yllyyyylyo.", ".ylyyyyyyyo.", "ylyyyoolyyyo", "ylyyoyyyyyyo", "ylyyoooyyyyo", "ylyyoyyyyyyo", ".yyyyooyyyo.", ".yyyyyyyyoo.", "..yyyyyyoo..", "...oooooo..."]],
        "pill": [["............", ".......rrr..", "......rrrrr.", ".....rwrrrrr", "....rwrrrrrr", "...wwrrrrrr.", "..wwwwrrrr..", ".wwwwwwrr...", "wwwwwwww....", "wwwwwww.....", ".wwwww......", "..www......."]],
        "key": [["............", "...yyy......", "..y...y.....", ".y.....y....", ".y.....yyyyy", ".y.....yyyyy", "..y...y..y.y", "...yyy...y.y"]],
        "rocket": [["......ww....", ".....wwww...", "....wwwwww..", "....wwsswww.", "....wwsswww.", "....wwwwww..", "..rrwwwwwrr.", ".rrrwwwwwrrr", ".rr.eeeee.rr", "....oyyo....", ".....oo....."], ["......ww....", ".....wwww...", "....wwwwww..", "....wwsswww.", "....wwsswww.", "....wwwwww..", "..rrwwwwwrr.", ".rrrwwwwwrrr", ".rr.eeeee.rr", "....yllyo...", "....oyyo....", ".....oo....."]],
        "trophy": [[".yyyyyyyyyy.", "yylyyyyyyoyy", "y.lyyyyyyo.y", "y.lyyyyyyo.y", "yylyyyyyyoyy", "..yyyyyyyo..", "...yyyyyo...", "....yyyo....", ".....yo.....", "....yyyo....", "...uuuuuu..."]],
        "ball": [["....wwww....", "..wwkkwwww..", ".wwkkkkwwww.", ".wwwkkwwwkw.", "wwwwwwwwkkkw", "wkkwwwwwkkww", "wkkkwwwwwwww", "wkkwwwkkwwww", ".wwwwkkkkww.", ".wwwwwkkwww.", "..twwwwwtt..", "....tttt...."]],
        "weight": [["............", "............", ".xx......xx.", ".xx......xx.", "xxx......xxx", "xxxeeeeeexxx", "xxxeeeeeexxx", "xxx......xxx", ".xx......xx.", ".xx......xx."]],

        // MARK: Good things
        "coffee": [["...w...w....", "....w...w...", "...w...w....", "............", ".wwwwwwwww..", ".wnnnnnnwwww", ".wwwwwwwww.w", ".wwwwwwwww.w", ".wwwwwwwwww.", "..wwwwwww...", "ttttttttttt."], ["....w...w...", "...w...w....", "....w...w...", "............", ".wwwwwwwww..", ".wnnnnnnwwww", ".wwwwwwwww.w", ".wwwwwwwww.w", ".wwwwwwwwww.", "..wwwwwww...", "ttttttttttt."]],
        "food": [["............", ".e.e.e..ee..", ".e.e.e.eee..", ".e.e.e.eee..", ".eeeee.eee..", "..eee..eee..", "...e...eee..", "...e....e...", "...e....e...", "...e....e...", "...e....e..."]],
        "pizza": [["............", "nnnnnnnnnnnn", "yyyyyyyyyyyy", ".yyrryyyyyy.", ".yyrryyyryy.", "..yyyyyrry..", "..yygyyyyy..", "...yyyyyy...", "...yyrryy...", "....yrry....", "....yyyy....", ".....yy....."]],
        "cake": [["..y...y...y.", "..o...o...o.", "..w...s...w.", "..w...s...w.", ".pppppppppp.", "pppppppppppp", "wpwwppwwpwwp", "wwwwwwwwwwww", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "tttttttttttt"], ["..o...o...o.", "..y...y...y.", "..w...s...w.", "..w...s...w.", ".pppppppppp.", "pppppppppppp", "wpwwppwwpwwp", "wwwwwwwwwwww", "nnnnnnnnnnnn", "nnnnnnnnnnnn", "tttttttttttt"]],
        "plant": [["......gg....", ".gg..gggg...", "gggg.gggg...", "ggggggg..ggg", ".gggdg.ggggg", "...ggd.dggg.", ".....ddd....", ".....dd.....", "..oooooooo..", "..rrrrrrrr..", "...rrrrrr...", "...cccccc..."]],
        "flower": [["....ppp.....", "...ppppp....", ".pppppppp...", "pppplyppppp.", "ppplyyyppp..", "pppplyppppp.", ".pppppppp...", "...ppppp....", "....pgp.....", ".gg..g..gg..", "..gggggg....", ".....g......"]],
        "tree": [["....gggg....", "..gggggggg..", ".ggglgggggg.", "gggggggglggg", "gglggggggggg", "dgggggglgggd", ".dgggggggdd.", "..dddnnddd..", ".....nn.....", ".....nn.....", "....nnnn...."]],
        "xmas": [[".....yy.....", ".....yy.....", "....gggg....", "...gggrgg...", "....gggg....", "...gsgggg...", "..ggggggyg..", "...gggggg...", "..grggggsg..", ".gggggyggggg", ".....nn.....", ".....nn....."], [".....ll.....", ".....yy.....", "....gggg....", "...gggygg...", "....gggg....", "...grgggg...", "..ggggggsg..", "...gggggg...", "..gyggggrg..", ".gggggsggggg", ".....nn.....", ".....nn....."]],
        "fire": [[".....r......", ".....rr.....", "....rrr.r...", "...rrrr.rr..", "..rrorrrrr..", "..rroorrorr.", ".rrooooorrr.", ".rroyyooorr.", ".rroyyyoorr.", ".rrolyyyorr.", "..roollyor..", "...rrrrrr..."], ["......r.....", ".....rr.....", "...rrrr.....", "..rrrrr.r...", "..rrrorrrr..", ".rrroororrr.", ".rrooooorrr.", ".rrooyyoorr.", ".rroyyyoorr.", ".rroyyllorr.", "..royllyor..", "...rrrrrr..."]],

        // MARK: Someone
        "frog": [["..gg....gg..", ".gwwg..gwwg.", ".gwkggggkwg.", ".gggggggggg.", "gggggggggggg", "gkggggggggkg", "ggkkkkkkkkgg", ".gggggggggg.", ".glllllllgg.", "gggllllllggg", "gg.gg..gg.gg"], ["............", "..gg....gg..", ".gggg..gggg.", ".gkkggggkkg.", "gggggggggggg", "gkggggggggkg", "ggkkkkkkkkgg", ".gggggggggg.", ".glllllllgg.", "gggllllllggg", "gg.gg..gg.gg"]],
        "cat": [[".o........o.", ".oo......oo.", ".opo....opo.", ".oooooooooo.", "oooooooooooo", "ookooooookoo", "ookooooookoo", "ooooopppoooo", "owwwwkwwwwwo", ".wwwkwkwwww.", "..wwwwwwww.."]],
        "dog": [[".uu......uu.", "uuunnnnnnuuu", "uunnnnnnnnuu", "uunnnnnnnnuu", "uunkwnnkwnuu", "uunkknnkknuu", ".nnnnnnnnnn.", ".nnwkkkkwnn.", "..wwwkkwwww.", "..wwwwwwww..", "...wwrrww...", ".....rr....."]],
        "person": [["....tttt....", "...tttttt...", "...tttttt...", "...tttttt...", "....tttt....", "............", "..ssssssss..", ".ssssssssss.", ".ssssssssss.", ".ssssssssss.", ".bbbbbbbbbb."]],
        "people": [["..tt....tt..", ".tttt..tttt.", ".tttt..tttt.", "..tt....tt..", "............", ".rrrr..ssss.", "rrrrrrssssss", "rrrrrrssssss", "rrrrrrssssss", "ccccccbbbbbb"]],
    ]
}
