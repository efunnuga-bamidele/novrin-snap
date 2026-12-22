import NovrinUI

extension Emblem {
    static let snap = Emblem(light: 0xFFC6E0, middle: 0xC0286F, dark: 0x5A0F38, body: Emblem.square, marks: [
        .init("M66 98V78a12 12 0 0 1 12-12h20M142 66h20a12 12 0 0 1 12 12v20M174 142v20a12 12 0 0 1-12 12h-20M98 174H78a12 12 0 0 1-12-12v-20", stroke: 12),
        .init("M120 94a26 26 0 1 1 0 52 26 26 0 1 1 0-52Z", opacity: 0.85),
    ])
    static let recent = Emblem(light: 0xCFEAFF, middle: 0x2A7FDC, dark: 0x122B73, body: Emblem.folded, marks: [
        .init("M74 92h92v72H74Z", stroke: 10),
        .init("M80 156l26-30 20 20 14-14 22 24Z", opacity: 0.8),
    ])
}
