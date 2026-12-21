import SwiftUI
import AppKit

enum DS {
    enum Space {
        static let xs:CGFloat = 4, s:CGFloat = 8, m:CGFloat = 12, l:CGFloat = 16, xl:CGFloat = 24
    }
    enum Radius {
        static let s:CGFloat = 7, m:CGFloat = 11, l:CGFloat = 16
    }
    enum TypeStyle {
        static let page = Font.title2.weight(.semibold)
        static let section = Font.headline
        static let body = Font.body
        static let meta = Font.caption
        static let mono = Font.system(.caption,design:.monospaced)
        static let code = Font.system(.body,design:.monospaced)
        static let count = Font.system(.largeTitle,design:.rounded).weight(.semibold)
    }
    private static func adaptive(light:NSColor,dark:NSColor) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
        })
    }
    static let accent = adaptive(
        light:NSColor(srgbRed:0.12,green:0.48,blue:0.78,alpha:1),
        dark:NSColor(srgbRed:0.48,green:0.75,blue:1,alpha:1)
    )
    static let accentDeep = adaptive(
        light:NSColor(srgbRed:0.08,green:0.34,blue:0.65,alpha:1),
        dark:NSColor(srgbRed:0.20,green:0.52,blue:0.86,alpha:1)
    )
    static let accentBright = adaptive(
        light:NSColor(srgbRed:0.38,green:0.72,blue:0.96,alpha:1),
        dark:NSColor(srgbRed:0.34,green:0.65,blue:0.94,alpha:1)
    )
    static let onAccent = Color.white
    static let hairline = adaptive(
        light:NSColor(srgbRed:0.18,green:0.39,blue:0.57,alpha:0.13),
        dark:NSColor(srgbRed:0.45,green:0.68,blue:0.88,alpha:0.20)
    )
    static let hover = accent.opacity(0.075)
    static let selection = accent.opacity(0.17)
    static let selected = LinearGradient(colors:[accentBright,accent,accentDeep],startPoint:.topLeading,endPoint:.bottomTrailing)
    static let primaryGradient = LinearGradient(colors:[accentBright,accent,accentDeep],startPoint:.topLeading,endPoint:.bottomTrailing)
    static let wash = adaptive(
        light:NSColor(srgbRed:0.52,green:0.78,blue:0.96,alpha:0.10),
        dark:NSColor(srgbRed:0.12,green:0.35,blue:0.58,alpha:0.19)
    )
    static let inset = accent.opacity(0.035)
    static let highlight = Color.white.opacity(0.20)
    static let shadow = Color.black.opacity(0.075)
    static let header:CGFloat = 58
}

struct Row<Control:View>:View {
    let label:String
    let control:Control
    init(_ label:String,@ViewBuilder control:()->Control) {
        self.label = label
        self.control = control()
    }
    var body:some View {
        HStack(spacing:DS.Space.m) {
            Text(label).fixedSize()
            Spacer(minLength:DS.Space.xs)
            control
        }.frame(minHeight:32)
    }
}

struct StatusPill:View {
    let live:Bool
    let port:UInt16
    var compact = false
    var service = ""
    private var state:String {
        if service.isEmpty { return live ? "En ejecución" : "Detenido" }
        return service + (live ? " activo" : " inactivo")
    }
    var body:some View {
        HStack(spacing:DS.Space.xs) {
            LiveDot(live:live)
            if !compact { Text(state) }
            Text(":" + String(port)).font(DS.TypeStyle.mono)
        }.font(DS.TypeStyle.meta.weight(.medium))
            .padding(.horizontal,DS.Space.s).padding(.vertical,DS.Space.xs)
            .background(Capsule().fill((live ? Color.green : Color.primary).opacity(0.1)))
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(state + ", puerto " + String(port)))
            .help(state + " · " + String(port))
    }
}

struct HoverRow:ViewModifier {
    var selected:Bool
    @State private var inside = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content:Content) -> some View {
        content.contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius:DS.Radius.s).fill(selected ? DS.selection : (inside ? DS.hover : .clear)))
            .onHover { value in withAnimation(still ? nil : .easeOut(duration:0.12)) { inside = value } }
    }
}
struct LiveDot:View {
    let live:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pulse = false
    var body:some View {
        Circle().fill(live ? Color.green : Color.secondary).frame(width:7,height:7)
            .overlay {
                if live && !still {
                    Circle().stroke(Color.green).scaleEffect(pulse ? 1.7 : 1)
                        .opacity(pulse ? 0 : 0.6)
                        .animation(.easeOut(duration:1.6).repeatForever(autoreverses:false),value:pulse)
                        .onAppear { pulse = true }.onDisappear { pulse = false }
                }
            }
    }
}

struct LynkoButton:ButtonStyle {
    enum Kind { case primary, secondary, icon }
    let kind:Kind
    init(_ kind:Kind = .secondary) { self.kind = kind }
    func makeBody(configuration:Configuration) -> some View {
        StyledLabel(configuration:configuration,kind:kind)
    }
    private struct StyledLabel:View {
        let configuration:ButtonStyleConfiguration
        let kind:Kind
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        private var fill:Color {
            if hover && enabled { return DS.selection }
            return kind == .icon ? .clear : DS.hover
        }
        var body:some View {
            configuration.label.font(DS.TypeStyle.body.weight(.medium))
                .foregroundColor(kind == .primary ? DS.onAccent : .primary)
                .padding(.horizontal,kind == .icon ? DS.Space.s : DS.Space.m)
                .padding(.vertical,DS.Space.xs).frame(minHeight:29)
                .background {
                    RoundedRectangle(cornerRadius:DS.Radius.s)
                        .fill(kind == .primary ? DS.primaryGradient : LinearGradient(colors:[fill,fill],startPoint:.top,endPoint:.bottom))
                        .shadow(color:kind == .primary ? DS.accent.opacity(0.20) : .clear,radius:5,y:2)
                }
                .contentShape(Rectangle()).opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
                .brightness(kind == .primary && enabled && hover ? 0.05 : 0)
                .onHover { hover = $0 }
        }
    }
}
