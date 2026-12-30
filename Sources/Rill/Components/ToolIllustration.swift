import SwiftUI

/// Small paper scenes use the same horizon, folds and motion as the Library.
/// A single canvas moves only the illustration, never a control or a form.
enum ToolArtwork {
    case environments, security, mock, runner, workspace, specification, connection, history
    case command, requestImport, snapshot, search, variables, backup, tls, broker, live, cookies,
        sync, files, preview
}

struct ToolIllustration: View {
    let scene: ToolArtwork
    @SwiftUI.Environment(\.colorScheme) private var scheme

    private let mint = Color(red: 0.36, green: 0.84, blue: 0.72)
    private let teal = Color(red: 0.02, green: 0.54, blue: 0.46)
    private let ink = Color(red: 0.03, green: 0.28, blue: 0.30)
    private let coral = Color(red: 0.98, green: 0.42, blue: 0.25)
    private let gold = Color(red: 1, green: 0.75, blue: 0.39)
    private let cream = Color(red: 1, green: 0.95, blue: 0.81)

    var body: some View {
        PaperScene(period: 7) { canvas, phase in
            let glow = scheme == .dark ? mint : teal
            let lift = 6 * sin(phase)
            func paper(_ color: Color, _ points: [(CGFloat, CGFloat)]) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
                canvas.fill(path, with: .color(color))
            }
            func disc(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                canvas.fill(
                    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                    with: .color(color))
            }
            let sky = canvas.transform
            disc(gold, 261, 83 + lift, 54)
            paper(
                coral, [(212, 102 + lift), (311, 92 + lift), (292, 124 + lift), (240, 131 + lift)])
            canvas.paperStar(at: CGPoint(x: 81, y: 58 - lift), radius: 16, tint: glow)
            canvas.paperStar(at: CGPoint(x: 111, y: 31 + lift), radius: 8, tint: gold)
            paper(teal, [(10, 167), (126, 134), (231, 171), (319, 119), (383, 155), (205, 226)])
            paper(mint, [(6, 167), (126, 134), (187, 176)])
            paper(ink, [(208, 177), (319, 119), (264, 177)])
            canvas.translateBy(x: 0, y: lift)
            switch scene {
            case .environments:
                paper(ink, [(51, 179), (159, 29), (277, 179)])
                paper(mint, [(51, 179), (159, 29), (136, 172)])
                paper(cream, [(112, 94), (159, 29), (205, 88), (159, 73), (140, 101), (134, 82)])
                paper(teal, [(116, 192), (225, 103), (308, 184)])
                paper(mint, [(116, 192), (225, 103), (210, 175)])
                paper(cream, [(197, 126), (225, 103), (254, 131), (225, 122), (214, 134)])
            case .security:
                paper(ink, [(94, 59), (183, 19), (273, 59), (254, 144), (183, 207), (112, 144)])
                paper(teal, [(104, 64), (183, 29), (263, 64), (244, 138), (183, 194), (122, 138)])
                paper(mint, [(104, 64), (183, 29), (183, 194), (122, 138)])
                paper(cream, [(134, 107), (151, 92), (174, 117), (225, 64), (240, 80), (174, 151)])
            case .runner, .history:
                disc(ink, 174, 112, 93)
                disc(mint, 174, 112, 83)
                disc(cream, 174, 112, 75)
                canvas.translateBy(x: 174, y: 112)
                for _ in 0..<12 {
                    paper(teal, [(-3, -67), (3, -67), (3, -55), (-3, -55)])
                    canvas.rotate(by: .degrees(30))
                }
                if scene == .history {
                    paper(ink, [(-6, -45), (6, -45), (6, 0), (-6, 0)])
                }
                canvas.rotate(by: .degrees((scene == .runner ? 52 : 128) + 13 * sin(phase)))
                paper(coral, [(0, -62), (12, 16), (-12, 16)])
                disc(ink, 0, 0, 10)
            case .specification, .workspace:
                paper(ink, [(83, 66), (171, 66), (195, 87), (278, 87), (260, 187), (99, 187)])
                paper(mint, [(115, 51), (219, 28), (243, 163), (132, 178)])
                paper(cream, [(143, 30), (232, 30), (262, 60), (262, 170), (143, 170)])
                paper(gold, [(232, 30), (262, 60), (232, 60)])
                for y in [74, 96, 118] {
                    let y = CGFloat(y)
                    paper(teal, [(163, y), (233, y), (233, y + 9), (163, y + 9)])
                }
                if scene == .workspace {
                    paper(
                        teal,
                        [(69, 103), (169, 103), (191, 119), (287, 119), (260, 187), (99, 187)])
                    paper(mint, [(69, 103), (169, 103), (191, 119), (99, 187)])
                }
            case .command:
                paper(ink, [(68, 39), (276, 39), (276, 183), (68, 183)])
                paper(mint, [(68, 39), (276, 39), (276, 68), (68, 68)])
                for x in [86, 104, 122] { disc(ink, CGFloat(x), 54, 5) }
                paper(
                    cream, [(107, 97), (119, 85), (160, 123), (119, 160), (107, 148), (135, 123)])
                paper(gold, [(164, 143), (226, 143), (226, 159), (164, 159)])
            case .requestImport:
                paper(ink, [(63, 112), (104, 90), (265, 90), (299, 112), (278, 180), (86, 180)])
                paper(
                    teal,
                    [
                        (63, 112), (136, 112), (156, 142), (207, 142), (226, 112), (299, 112),
                        (278, 180), (86, 180),
                    ])
                paper(mint, [(63, 112), (136, 112), (156, 142), (86, 180)])
                paper(
                    cream,
                    [(166, 16), (196, 16), (196, 79), (235, 79), (181, 130), (127, 79), (166, 79)])
                paper(gold, [(181, 16), (196, 16), (196, 79), (235, 79), (181, 130)])
            case .preview:
                paper(
                    ink,
                    [
                        (53, 109), (106, 53), (180, 28), (251, 51), (314, 109), (252, 160),
                        (180, 185), (106, 164),
                    ])
                paper(
                    cream,
                    [
                        (70, 109), (116, 68), (180, 44), (241, 66), (293, 109), (239, 147),
                        (180, 169), (113, 148),
                    ])
                disc(teal, 181, 106, 62)
                disc(mint, 181, 106, 49)
                disc(ink, 181, 106, 35)
                canvas.paperStar(at: CGPoint(x: 165, y: 86), radius: 23, tint: cream)
                disc(cream, 200, 120, 7)
            case .snapshot:
                paper(
                    ink,
                    [
                        (68, 58), (126, 58), (144, 32), (215, 32), (235, 58), (295, 58), (295, 178),
                        (68, 178),
                    ])
                paper(teal, [(68, 78), (295, 78), (295, 178), (68, 178)])
                paper(mint, [(68, 78), (178, 78), (129, 178), (68, 178)])
                disc(ink, 181, 113, 62)
                disc(cream, 181, 113, 53)
                disc(teal, 181, 113, 41)
                disc(ink, 181, 113, 28)
                disc(mint, 169, 101, 12)
                disc(gold, 266, 96, 9)
            case .search:
                paper(ink, [(174, 121), (201, 96), (283, 165), (257, 190)])
                paper(mint, [(210, 132), (222, 121), (277, 165), (264, 175)])
                disc(ink, 153, 94, 79)
                disc(mint, 153, 94, 68)
                disc(cream, 153, 94, 55)
                paper(
                    teal,
                    [
                        (103, 112), (140, 74), (164, 98), (188, 75), (206, 108), (171, 146),
                        (135, 146),
                    ])
                paper(ink, [(104, 114), (140, 74), (143, 144)])
            case .variables:
                for (index, y) in [35, 91, 147].enumerated() {
                    let y = CGFloat(y)
                    let knob = CGFloat([122, 224, 162][index])
                    paper(ink, [(78, y), (280, y), (280, y + 27), (78, y + 27)])
                    paper(mint, [(78, y), (knob, y), (knob, y + 27), (78, y + 27)])
                    disc(teal, knob, y + 13, 26)
                    disc(cream, knob, y + 13, 18)
                }
            case .backup:
                paper(ink, [(85, 70), (283, 70), (271, 177), (94, 177)])
                paper(teal, [(85, 70), (212, 87), (206, 186), (94, 177)])
                paper(mint, [(70, 51), (163, 24), (291, 43), (213, 74)])
                paper(cream, [(70, 51), (213, 74), (213, 103), (70, 80)])
                paper(gold, [(213, 74), (291, 43), (291, 72), (213, 103)])
                paper(cream, [(118, 112), (179, 121), (179, 143), (118, 134)])
            case .tls:
                disc(ink, 155, 86, 62)
                disc(mint, 155, 86, 51)
                disc(ink, 155, 86, 34)
                paper(teal, [(73, 81), (237, 81), (237, 186), (73, 186)])
                paper(mint, [(73, 81), (155, 81), (155, 186), (73, 186)])
                disc(ink, 155, 121, 18)
                paper(ink, [(148, 124), (162, 124), (171, 162), (139, 162)])
                disc(gold, 239, 144, 39)
                paper(
                    cream, [(216, 143), (224, 135), (235, 145), (255, 123), (264, 132), (235, 164)])
            case .live:
                paper(
                    ink,
                    [
                        (60, 92), (108, 92), (134, 52), (166, 128), (203, 25), (233, 100),
                        (311, 100), (287, 123), (220, 123), (204, 83), (168, 183), (132, 100),
                        (117, 115), (60, 115),
                    ])
                paper(
                    mint,
                    [
                        (60, 85), (102, 85), (134, 39), (166, 114), (202, 10), (239, 93), (311, 93),
                        (311, 109), (227, 109), (204, 59), (167, 163), (131, 76), (111, 102),
                        (60, 102),
                    ])
                disc(cream, 63, 94, 16)
                disc(gold, 311, 101, 16)
            case .broker, .connection, .sync:
                let nodes: [(CGFloat, CGFloat)] =
                    scene == .broker
                    ? [(86, 52), (86, 150), (274, 101)]
                    : scene == .connection
                        ? [(80, 155), (186, 40), (286, 155)] : [(87, 99), (273, 99)]
                for (x, y) in nodes {
                    var link = Path()
                    link.move(to: CGPoint(x: x, y: y))
                    link.addLine(to: CGPoint(x: 181, y: 101))
                    canvas.stroke(link, with: .color(mint), lineWidth: 13)
                    disc(ink, x, y, 33)
                    disc(mint, x, y, 23)
                    disc(cream, x, y, 12)
                }
                if scene == .broker {
                    paper(teal, [(134, 67), (227, 67), (227, 135), (134, 135)])
                    paper(cream, [(134, 67), (227, 67), (181, 105)])
                } else {
                    disc(teal, 181, 103, 37)
                    disc(gold, 181, 103, 24)
                }
            case .cookies:
                disc(ink, 166, 106, 88)
                disc(gold, 166, 102, 78)
                disc(cream, 160, 96, 71)
                for (x, y) in [(144, 59), (192, 75), (122, 109), (161, 135), (209, 118)] {
                    disc(teal, CGFloat(x), CGFloat(y), 12)
                }
            case .files:
                paper(teal, [(71, 73), (177, 32), (291, 73), (291, 161), (177, 187), (71, 161)])
                paper(ink, [(177, 111), (291, 73), (291, 161), (177, 187)])
                paper(mint, [(71, 73), (177, 32), (291, 73), (177, 111)])
                paper(cream, [(115, 57), (137, 49), (247, 87), (247, 125), (225, 132), (225, 95)])
            case .mock:
                for (index, x) in [66, 154, 242].enumerated() {
                    let x = CGFloat(x)
                    let y: CGFloat = index == 1 ? 34 : 83
                    paper(
                        ink, [(x, y + 18), (x + 38, y), (x + 76, y + 18), (x + 76, 180), (x, 180)])
                    paper(teal, [(x, y + 18), (x + 38, y + 36), (x + 38, 180), (x, 180)])
                    paper(mint, [(x, y + 18), (x + 38, y), (x + 76, y + 18), (x + 38, y + 36)])
                    for row in 0..<3 {
                        disc(row == 1 ? coral : gold, x + 55, y + 47 + CGFloat(row * 15), 5)
                    }
                }
            }
            canvas.transform = sky
            paper(ink, [(14, 169), (195, 187), (370, 157), (264, 214), (158, 233), (60, 207)])
            paper(teal, [(14, 169), (194, 202), (370, 157), (158, 233)])
            paper(mint, [(14, 169), (195, 187), (370, 157), (194, 202)])
            canvas.translateBy(x: 19 * sin(2 * phase), y: 0)
            paper(cream, [(99, 193), (213, 199), (167, 202)])
            paper(mint, [(166, 216), (269, 195), (229, 207)])
        }
    }
}
