import AgentWorldArt
import AgentWorldKit
import TerminalUI
import AppKit
import SwiftUI

/// The project as a map: every source file a dot (sized by lines, colored by
/// folder), a line for each file that uses another. Files with uncommitted
/// changes wear a ring, the ones your agents touched glow in their CLI's
/// color. Hover to see a file's neighbors, click for what it uses and what
/// uses it, and hand it to the terminal.
struct ProjectMapView: View {
    @EnvironmentObject private var model: AppModel
    @State private var yaw = 0.6
    @State private var pitch = 0.35
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var dragStart: DragStart?
    @State private var dragging = false
    @State private var draggedNode: Int?
    @State private var dragNodeOffset: CGSize = .zero
    @State private var pointer: CGPoint?
    @StateObject private var web = WebPhysics()
    @State private var pinchStart: CGFloat?
    /// Set when a script asked for a view: the map stops turning by itself.
    @State private var frozen = false
    @State private var hovered: Int?
    @State private var selected: Int?
    @State private var search = ""
    @FocusState private var searching: Bool
    /// ⇧-click a second file: the shortest chain of links between the two.
    @State private var pathEnd: Int?
    /// Dots colored by the clusters the links form, or by folder.
    @AppStorage("mapColorBy") private var colorBy = "clusters"
    @AppStorage("mapInsights") private var showsInsights = true
    /// Flat (a 2D interactive spiderweb you pan, zoom and pull) or turning in 3D.
    @AppStorage("mapFlat") private var flat = true
    /// The map turns slowly by itself (until you hover, select or drag).
    @AppStorage("mapSpin") private var spins = true
    /// Files that link to nothing, on the outer shell.
    @AppStorage("mapShowLoose") private var showsLoose = true

    /// Cohesive obsidian-studio categorical hues, in fixed order; more clusters share muted gray.
    static let groupColors: [Color] = [0x60A5FA, 0xF59E56, 0x34D399, 0xFBBF24, 0xF472B6, 0x4ADE80, 0xA78BFA, 0x38BDF8]
        .map { Color(rgb: RGB(hex: $0)) }
    static let otherColor = Palette.faint

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.border).frame(height: 1)
            HStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    if let map = model.projectMap, map.folder == model.selectedFolder {
                        canvas(map)
                        legend(map).padding(12)
                        if showsInsights {
                            insights(map).padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    } else {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Reading the project…").font(.mono(11)).foregroundStyle(Palette.muted)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                if let map = model.projectMap, let selected, map.graph.nodes.indices.contains(selected) {
                    Rectangle().fill(Palette.border).frame(width: 1)
                    detail(map, selected).frame(width: 290)
                }
            }
        }
        .background(Palette.background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.cardRim, lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 36, y: 14)
        .onReceive(Timer.publish(every: 1.0 / 24, on: .main, in: .common).autoconnect()) { _ in
            if spins, !flat, !frozen, !dragging, hovered == nil, selected == nil, NSApp.isActive { yaw += 0.0045 }
        }
        .onReceive(model.$mapCamera) { request in
            guard let request, request.count >= 3 else { return }
            yaw = request[0]
            pitch = request[1]
            zoom = CGFloat(request[2])
            pan = .zero
            frozen = true
            model.mapCamera = nil
        }
        .onExitCommand {
            if pathEnd != nil { pathEnd = nil } else if selected != nil { selected = nil } else { model.showsMap = false }
        }
        .onReceive(model.$mapFocus.combineLatest(model.$projectMap.map { $0?.folder })) { path, _ in
            // "A" selects A; "A>B" also shows the way from A to B.
            guard let path, let map = model.projectMap else { return }
            func find(_ name: String) -> Int? { map.graph.nodes.firstIndex { $0.path == name || $0.path.hasSuffix("/" + name) } }
            let parts = path.components(separatedBy: ">")
            guard let index = find(parts[0]) else { return }
            selected = index
            pathEnd = parts.count > 1 ? find(parts[1]) : nil
            model.mapFocus = nil
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Palette.accent)
            Text("Map of \(model.workspaceName(model.selectedFolder))").font(.mono(14, .bold)).foregroundStyle(Palette.cream)
            if let map = model.projectMap, map.folder == model.selectedFolder {
                Text("\(map.graph.nodes.count) files · \(map.graph.edges.count) links" + (map.linked.contains(false) ? " · \(map.linked.filter { !$0 }.count) unlinked" : ""))
                    .font(.mono(11)).foregroundStyle(Palette.muted)
            }
            Spacer()
            StudioSegment(selection: $colorBy, options: [
                ("clusters", { Text("Clusters") }),
                ("folders", { Text("Folders") }),
            ])
            .help("Color the files by the clusters their links form, or by the folder they're in")
            ChromeButton(symbol: "lightbulb", active: showsInsights, help: "Hubs and surprising links") { showsInsights.toggle() }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.muted)
                TextField("Find a file", text: $search)
                    .textFieldStyle(.plain)
                    .font(.mono(11.5))
                    .focused($searching)
                    .frame(width: 170)
                    .onSubmit { selectFirstMatch() }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.background))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(searching ? Palette.accent.opacity(0.6) : Palette.border))
            StudioSegment(selection: $flat, options: [
                (true, { Text("2D") }),
                (false, { Text("3D") }),
            ])
            .help("A flat map you pan and zoom, or a 3D one you turn")
            if !flat {
                ChromeButton(symbol: "rotate.3d", active: spins, help: "Turn the map slowly (it stops while you hover, select or drag)") { spins.toggle() }
            }
            ChromeButton(symbol: "circle.dotted", active: showsLoose, help: "Files that link to nothing, on the outer shell") { showsLoose.toggle() }
            ChromeButton(symbol: "arrow.up.left.and.down.right.magnifyingglass", help: "Reset the view (or double-click the map)") { resetView() }
            ChromeButton(symbol: "arrow.clockwise", help: "Read the project again") { model.buildProjectMap(model.selectedFolder) }
            ChromeButton(symbol: "xmark", help: "Close (esc)") { model.showsMap = false }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Palette.panel)
    }

    // MARK: - Canvas (3D)

    /// A camera orbiting the 3D layout (a ball of radius 500). A gentle
    /// perspective makes near files bigger and brighter than far ones.
    struct Camera {
        static let radius = 500.0
        static let eye = 1700.0
        let yaw: Double
        let pitch: Double
        let size: CGSize
        let zoom: CGFloat
        let pan: CGSize

        struct Projected {
            let point: CGPoint
            /// -1 (far) … 1 (near).
            let depth: Double
            /// Perspective scale, around 1.
            let factor: CGFloat
        }

        func project(_ p: GraphLayout3D.Point) -> Projected {
            let cosY = cos(yaw), sinY = sin(yaw), cosP = cos(pitch), sinP = sin(pitch)
            let x1 = p.x * cosY + p.z * sinY
            let z1 = -p.x * sinY + p.z * cosY
            let y2 = p.y * cosP - z1 * sinP
            let z2 = p.y * sinP + z1 * cosP
            let factor = Self.eye / (Self.eye - z2)
            let fit = Double(min(size.width, size.height)) / (1.95 * Self.radius) * Double(zoom)
            return Projected(
                point: CGPoint(x: Double(size.width) / 2 + Double(pan.width) + x1 * factor * fit,
                               y: Double(size.height) / 2 + Double(pan.height) - y2 * factor * fit),
                depth: max(-1, min(1, z2 / Self.radius)), factor: CGFloat(factor))
        }
    }

    /// Everything one frame needs, worked out once.
    private struct Frame {
        let map: ProjectMap
        let camera: Camera
        let projected: [Camera.Projected]
        /// The files to draw, far to near.
        let order: [Int]
        let focus: Int?
        let neighbors: Set<Int>?
        let matches: Set<Int>?
        let routeLinks: Set<[Int]>
        let changed: [String: FileChange]
        let touched: [String: Color]
        let hubs: Set<Int>
    }

    private struct DragStart {
        let yaw: Double
        let pitch: Double
        let pan: CGSize
        /// ⌥ held: move the map instead of turning it.
        let moves: Bool
    }

    private func canvas(_ map: ProjectMap) -> some View {
        let changed = model.changesByWorkspacePath(map.folder)
        let touched = touchedColors(map)
        let matches = searchMatches(map)
        let hubs = Set(map.hubs.prefix(6).map(\.node))
        return GeometryReader { geometry in
            let camera = Camera(yaw: yaw, pitch: pitch, size: geometry.size, zoom: zoom, pan: pan)
            // Flat: the 2D spiderweb layout; 3D: the ball through the camera.
            let plane = Transform(bounds: map.bounds, size: geometry.size, zoom: zoom, pan: pan)
            let baseProjected = flat
                ? map.positions.map { Camera.Projected(point: plane.point($0), depth: 1, factor: 1) }
                : map.positions3D.map { camera.project($0) }
            let focus = draggedNode ?? hovered ?? selected
            let route = routeNodes(map)
            let routeLinks = Set(zip(route, route.dropFirst()).flatMap { [[$0, $1], [$1, $0]] })
            let neighbors = route.isEmpty ? focus.map { Set(map.uses[$0] + map.usedBy[$0] + [$0]) } : Set(route)
            let basePoints = baseProjected.map(\.point)
            let needsAnimation = !touched.isEmpty || (flat && (pointer != nil || draggedNode != nil || !web.isSettled))

            TimelineView(.animation(minimumInterval: 1 / 60, paused: !needsAnimation)) { context in
                let now = context.date.timeIntervalSinceReferenceDate
                let pulse = 0.5 + 0.5 * sin(now * 3)
                let projected: [Camera.Projected] = flat
                    ? web.displaced(base: baseProjected, now: now, map: map, pointer: pointer, hovered: hovered,
                                    draggedNode: draggedNode, dragOffset: dragNodeOffset)
                    : baseProjected
                let order = map.graph.nodes.indices
                    .filter { showsLoose || map.linked[$0] || $0 == focus || (matches?.contains($0) ?? false) }
                    .sorted { projected[$0].depth < projected[$1].depth }
                let frame = Frame(map: map, camera: camera, projected: projected, order: order, focus: focus, neighbors: neighbors,
                                  matches: matches, routeLinks: routeLinks, changed: changed, touched: touched, hubs: hubs)
                Canvas { graphics, size in
                    drawBackdrop(&graphics, size)
                    drawLinks(&graphics, frame)
                    drawFiles(&graphics, frame, pulse: pulse)
                    drawNames(&graphics, frame)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    pointer = location
                    if draggedNode == nil {
                        let currentProjected = flat ? web.currentProjected(base: baseProjected) : baseProjected
                        let order = map.graph.nodes.indices.filter { showsLoose || map.linked[$0] || $0 == focus }
                        let hitFrame = Frame(map: map, camera: camera, projected: currentProjected, order: order, focus: focus, neighbors: neighbors,
                                             matches: matches, routeLinks: routeLinks, changed: changed, touched: touched, hubs: hubs)
                        hovered = nearest(hitFrame, to: location)
                    }
                case .ended:
                    pointer = nil
                    if draggedNode == nil { hovered = nil }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        if dragStart == nil && draggedNode == nil {
                            if flat, !NSEvent.modifierFlags.contains(.option) {
                                let currentProjected = web.currentProjected(base: baseProjected)
                                let order = map.graph.nodes.indices.filter { showsLoose || map.linked[$0] }
                                let hitFrame = Frame(map: map, camera: camera, projected: currentProjected, order: order, focus: focus, neighbors: neighbors,
                                                     matches: matches, routeLinks: routeLinks, changed: changed, touched: touched, hubs: hubs)
                                if let hit = nearest(hitFrame, to: value.startLocation) {
                                    draggedNode = hit
                                    hovered = hit
                                    dragging = true
                                }
                            }
                            if draggedNode == nil {
                                dragStart = DragStart(yaw: yaw, pitch: pitch, pan: pan, moves: NSEvent.modifierFlags.contains(.option))
                                dragging = true
                            }
                        }
                        if draggedNode != nil {
                            dragNodeOffset = value.translation
                            pointer = value.location
                            return
                        }
                        guard let start = dragStart else { return }
                        if start.moves || flat {
                            pan = CGSize(width: start.pan.width + value.translation.width, height: start.pan.height + value.translation.height)
                        } else {
                            yaw = start.yaw + Double(value.translation.width) * 0.008
                            pitch = max(-1.45, min(1.45, start.pitch + Double(value.translation.height) * 0.008))
                        }
                    }
                    .onEnded { _ in
                        dragStart = nil
                        draggedNode = nil
                        dragNodeOffset = .zero
                        dragging = false
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        if pinchStart == nil { pinchStart = zoom }
                        zoom = min(8, max(0.3, (pinchStart ?? 1) * value))
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { resetView() })
            .onTapGesture {
                // ⇧-click: the way from the selected file to this one.
                if NSEvent.modifierFlags.contains(.shift), selected != nil, let hovered, hovered != selected {
                    pathEnd = hovered
                } else {
                    selected = hovered
                    pathEnd = nil
                }
            }
            .background(ScrollZoom { delta in zoom = min(8, max(0.3, zoom * (1 + delta * 0.01))) })
            .overlay(alignment: .topLeading) {
                if let hovered, hovered != selected, draggedNode == nil, map.graph.nodes.indices.contains(hovered) {
                    let current = flat ? web.currentPoint(index: hovered, base: basePoints[hovered]) : basePoints[hovered]
                    tooltip(map, hovered).position(x: current.x, y: max(36, current.y - 38))
                }
            }
        }
        .background(Palette.background)
    }

    // MARK: - Drawing

    /// Subtle architectural dot-grid + studio spotlight in 2D; deep space glow in 3D.
    private func drawBackdrop(_ graphics: inout GraphicsContext, _ size: CGSize) {
        graphics.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [Color(rgb: RGB(hex: 0x131724)), Palette.background]),
            center: CGPoint(x: size.width / 2, y: size.height * 0.48), startRadius: 0, endRadius: max(size.width, size.height) * 0.65))
        if flat {
            let step: CGFloat = 28
            let ox = pan.width.truncatingRemainder(dividingBy: step)
            let oy = pan.height.truncatingRemainder(dividingBy: step)
            var dots = Path()
            var y = oy - step
            while y <= size.height + step {
                var x = ox - step
                while x <= size.width + step {
                    dots.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                    x += step
                }
                y += step
            }
            graphics.fill(dots, with: .color(Color.white.opacity(0.036)))
        }
    }

    /// Far things fade: 0.32 at the back, 1 at the front.
    private func fog(_ depth: Double) -> Double { 0.32 + 0.68 * (depth + 1) / 2 }

    private func nodeRadius(_ map: ProjectMap, _ index: Int, _ projected: Camera.Projected) -> CGFloat {
        var base: CGFloat = map.linked[index] ? 2.6 + CGFloat(log2(Double(max(1, map.graph.nodes[index].lines)))) * 0.72 : 1.6
        // The clusters past the first eight share gray: smaller, so the main ones stand out.
        if colorIndex(map, index) >= Self.groupColors.count { base *= 0.78 }
        if index == hovered || index == draggedNode { base *= 1.24 }
        return base * projected.factor * min(1.85, max(0.75, sqrt(zoom)))
    }

    /// A subtle organic silk arc between two points in 2D, or a straight chord in 3D.
    private func addWebEdge(to path: inout Path, from a: CGPoint, to b: CGPoint, seed: Int) {
        path.move(to: a)
        guard flat else {
            path.addLine(to: b)
            return
        }
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 12 else {
            path.addLine(to: b)
            return
        }
        let bend = min(24, length * 0.11) * (seed % 2 == 0 ? 1 : -1)
        let control = CGPoint(x: (a.x + b.x) / 2 - dy / length * bend, y: (a.y + b.y) / 2 + dx / length * bend)
        path.addQuadCurve(to: b, control: control)
    }

    /// Links first, drawn as delicate curved silk threads in 2D; focused links illuminate like a spiderweb.
    private func drawLinks(_ graphics: inout GraphicsContext, _ f: Frame) {
        let dimAll = f.focus != nil || !f.routeLinks.isEmpty
        var buckets: [Int: Path] = [:]
        var focusedOutgoing = Path()
        var focusedIncoming = Path()
        var routePath = Path()
        for edge in f.map.graph.edges {
            let a = f.projected[edge.from], b = f.projected[edge.to]
            let seed = edge.from * 31 + edge.to
            if !f.routeLinks.isEmpty {
                if f.routeLinks.contains([edge.from, edge.to]) {
                    addWebEdge(to: &routePath, from: a.point, to: b.point, seed: seed)
                    continue
                }
            } else if let focus = f.focus, edge.from == focus || edge.to == focus {
                if edge.from == focus {
                    addWebEdge(to: &focusedOutgoing, from: a.point, to: b.point, seed: seed)
                } else {
                    addWebEdge(to: &focusedIncoming, from: a.point, to: b.point, seed: seed)
                }
                continue
            }
            let bucket = flat ? 2 : min(3, Int((a.depth + b.depth + 2) / 4 * 4))
            let key = colorIndex(f.map, edge.from) * 4 + bucket
            addWebEdge(to: &buckets[key, default: Path()], from: a.point, to: b.point, seed: seed)
        }
        for (key, path) in buckets {
            let baseAlpha = flat ? 0.17 : (0.08 + 0.09 * Double(key % 4))
            let alpha = baseAlpha * (dimAll ? 0.22 : 1)
            let width: CGFloat = flat ? 0.85 : (0.6 + 0.25 * CGFloat(key % 4))
            graphics.stroke(path, with: .color(Self.shades[key / 4].opacity(alpha)), lineWidth: width)
        }
        if !focusedIncoming.isEmpty {
            graphics.stroke(focusedIncoming, with: .color(Palette.accent.opacity(0.20)), lineWidth: 4.0)
            graphics.stroke(focusedIncoming, with: .color(Palette.accent.opacity(0.90)), lineWidth: 1.45)
        }
        if !focusedOutgoing.isEmpty {
            graphics.stroke(focusedOutgoing, with: .color(Palette.cream.opacity(0.18)), lineWidth: 4.0)
            graphics.stroke(focusedOutgoing, with: .color(Palette.cream.opacity(0.88)), lineWidth: 1.45)
        }
        if !routePath.isEmpty {
            graphics.stroke(routePath, with: .color(Palette.cream.opacity(0.22)), lineWidth: 6.0)
            graphics.stroke(routePath, with: .color(Palette.cream.opacity(0.95)), lineWidth: 2.3)
        }
    }

    private func drawFiles(_ graphics: inout GraphicsContext, _ f: Frame, pulse: Double) {
        for index in f.order {
            let p = f.projected[index]
            let node = f.map.graph.nodes[index]
            let radius = nodeRadius(f.map, index, p)
            let dimmed = (f.neighbors.map { !$0.contains(index) } ?? false) || (f.matches.map { !$0.contains(index) } ?? false)
            let isFocused = index == f.focus
            let alpha = fog(p.depth) * (f.map.linked[index] ? 1 : 0.50) * (dimmed ? 0.14 : 1)
            let tint = color(f.map, index)
            let rect = CGRect(x: p.point.x - radius, y: p.point.y - radius, width: radius * 2, height: radius * 2)
            // A soft ambient aura around hubs, the hovered node, and agent-touched files.
            if !dimmed, let glow = f.touched[node.file] ?? (isFocused || f.hubs.contains(index) ? tint : nil) {
                let mult: CGFloat = f.touched[node.file] != nil ? (3.4 + 0.8 * pulse) : isFocused ? 3.8 : 2.8
                let reach = radius * mult
                let area = CGRect(x: p.point.x - reach, y: p.point.y - reach, width: reach * 2, height: reach * 2)
                graphics.fill(Path(ellipseIn: area), with: .radialGradient(
                    Gradient(colors: [glow.opacity(isFocused ? 0.45 : 0.30), glow.opacity(0)]), center: p.point, startRadius: radius * 0.5, endRadius: reach))
            }
            // Crisp dark halo in 2D so silk threads separate cleanly from the node circle.
            if flat, !dimmed {
                graphics.stroke(Path(ellipseIn: rect.insetBy(dx: -1.1, dy: -1.1)), with: .color(Palette.background.opacity(0.92)), lineWidth: 2.2)
            }
            graphics.fill(Path(ellipseIn: rect), with: .color(tint.opacity(alpha)))
            // Specular highlight only in 3D marble mode; 2D stays crisp flat vector.
            if !flat, radius >= 3.2, !dimmed {
                let spot = radius * 0.42
                let at = CGPoint(x: p.point.x - radius * 0.34, y: p.point.y - radius * 0.38)
                graphics.fill(Path(ellipseIn: CGRect(x: at.x - spot, y: at.y - spot, width: spot * 2, height: spot * 2)),
                              with: .color(Color.white.opacity(0.26 * alpha)))
            }
            if f.changed[node.file] != nil {
                graphics.stroke(Path(ellipseIn: rect.insetBy(dx: -2.6, dy: -2.6)), with: .color(Palette.warning.opacity(dimmed ? 0.25 : 0.95)), lineWidth: 1.5)
            }
            if index == selected || index == pathEnd || index == hovered || index == draggedNode {
                graphics.stroke(Path(ellipseIn: rect.insetBy(dx: -4.2, dy: -4.2)),
                                with: .color(Palette.cream.opacity(index == selected || index == pathEnd ? 0.95 : 0.65)), lineWidth: 1.4)
            }
        }
    }

    /// Names: the focused file and its neighbors, search hits, the hubs, and big files when zoomed in.
    private func drawNames(_ graphics: inout GraphicsContext, _ f: Frame) {
        // Labels that would land on one already drawn are skipped (the focused file and search hits always show).
        var taken: [CGRect] = []
        let nearFirst = f.order.reversed().sorted { a, b in
            let pa = a == f.focus || (f.matches?.contains(a) ?? false), pb = b == f.focus || (f.matches?.contains(b) ?? false)
            return pa && !pb
        }
        for index in nearFirst {
            let node = f.map.graph.nodes[index]
            let isNeighbor = f.neighbors?.contains(index) ?? false
            let isHit = f.matches?.contains(index) ?? false
            let isHub = f.hubs.contains(index) && zoom >= 0.85 && f.focus == nil && f.projected[index].depth > -0.2
            let show = isNeighbor || isHit || isHub || (zoom >= 2.2 && node.lines > 150) || zoom >= 3.5
            guard show, f.map.linked[index] || isHit || index == f.focus else { continue }
            let p = f.projected[index]
            let radius = nodeRadius(f.map, index, p)
            let isFocus = index == f.focus
            let at = CGPoint(x: p.point.x, y: p.point.y + radius + 12)
            let width = CGFloat(node.name.count) * (isFocus ? 7.0 : 6.1) + 12
            let box = CGRect(x: at.x - width / 2, y: at.y - 9, width: width, height: 18)
            if !isFocus, !isHit, index != pathEnd, taken.contains(where: { $0.intersects(box) }) { continue }
            taken.append(box)
            // Subtle dark pill behind labels so filenames stay effortlessly readable over the web.
            let pill = Path(roundedRect: box, cornerRadius: 5)
            graphics.fill(pill, with: .color(Palette.panel.opacity(isFocus ? 0.92 : 0.78)))
            if isFocus {
                graphics.stroke(pill, with: .color(Palette.borderStrong), lineWidth: 1)
            }
            graphics.draw(Text(node.name).font(.mono(isFocus ? 11 : 10, isFocus ? .semibold : .medium))
                            .foregroundColor(isFocus ? Palette.cream : Palette.text.opacity(0.7 + 0.3 * fog(p.depth))),
                          at: at, anchor: .center)
        }
    }

    /// The file under the pointer: the nearest on screen, the front one winning a tie.
    private func nearest(_ f: Frame, to location: CGPoint) -> Int? {
        var best: (index: Int, score: CGFloat)?
        for index in f.order {
            let p = f.projected[index]
            let distance = hypot(p.point.x - location.x, p.point.y - location.y)
            guard distance < max(9, nodeRadius(f.map, index, p) + 4) else { continue }
            let score = distance - CGFloat(p.depth) * 6
            if score < (best?.score ?? .infinity) { best = (index, score) }
        }
        return best?.index
    }

    private func resetView() {
        withAnimation(.easeOut(duration: 0.25)) {
            yaw = 0.6
            pitch = 0.35
            zoom = 1
            pan = .zero
        }
    }

    /// The group colors with "other" last.
    static let shades: [Color] = groupColors + [otherColor]

    private func colorIndex(_ map: ProjectMap, _ index: Int) -> Int {
        let group = colorBy == "clusters" ? map.cluster[index] : map.groupOf[index]
        return min(group, Self.groupColors.count)
    }

    private func tooltip(_ map: ProjectMap, _ index: Int) -> some View {
        let node = map.graph.nodes[index]
        return VStack(alignment: .leading, spacing: 2) {
            Text(node.path).font(.mono(10.5, .semibold)).foregroundStyle(Palette.cream)
            Text("\(node.lines) lines · uses \(map.uses[index].count) · used by \(map.usedBy[index].count)")
                .font(.mono(9.5)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.border))
        .fixedSize()
        .allowsHitTesting(false)
    }

    private func legend(_ map: ProjectMap) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let names = colorBy == "clusters" ? map.clusterNames : map.groups
            ForEach(Array(names.prefix(8).enumerated()), id: \.offset) { index, group in
                HStack(spacing: 6) {
                    Circle().fill(Self.groupColors[index]).frame(width: 8, height: 8)
                    Text(group).font(.mono(10)).foregroundStyle(Palette.text).lineLimit(1)
                }
            }
            if names.count > 8 {
                HStack(spacing: 6) {
                    Circle().fill(Self.otherColor).frame(width: 8, height: 8)
                    Text("\(names.count - 8) more \(colorBy == "clusters" ? "clusters" : "folders")").font(.mono(10)).foregroundStyle(Palette.muted)
                }
            }
            Rectangle().fill(Palette.border).frame(width: 120, height: 1).padding(.vertical, 2)
            HStack(spacing: 6) {
                Circle().stroke(Palette.warning, lineWidth: 1.6).frame(width: 9, height: 9)
                Text("uncommitted changes").font(.mono(10)).foregroundStyle(Palette.text)
            }
            HStack(spacing: 6) {
                Circle().fill(Palette.accent.opacity(0.4)).frame(width: 11, height: 11)
                Text("touched by an agent").font(.mono(10)).foregroundStyle(Palette.text)
            }
            Text(flat ? "hover or drag a file to pull the web · drag space to pan · scroll to zoom" : "drag to turn · ⌥-drag to move · scroll or pinch to zoom")
                .font(.mono(9)).foregroundStyle(Palette.faint).padding(.top, 2)
        }
        .padding(12)
        .fixedSize()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.cardRim, lineWidth: 1))
    }

    // MARK: - Detail

    private func detail(_ map: ProjectMap, _ index: Int) -> some View {
        let node = map.graph.nodes[index]
        let full = URL(fileURLWithPath: map.folder).appendingPathComponent(node.file).path
        let change = model.changesByWorkspacePath(map.folder)[node.file]
        let target = model.focusedSession ?? model.panelSession ?? model.allSessions.first { $0.folder == map.folder }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(color(map, index)).frame(width: 9, height: 9)
                        Text(node.name).font(.mono(13.5, .bold)).foregroundStyle(Palette.cream).lineLimit(2)
                    }
                    Text(node.path)
                        .font(.mono(10)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("\(node.lines) lines").font(.mono(10.5)).foregroundStyle(Palette.text)
                        if let change {
                            ChangeBadge(kind: change.kind).scaleEffect(0.8)
                            LineCounts(change: change)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    if let target {
                        Button { model.reveal(target); model.mention(full, in: target) } label: {
                            Label("Mention in \(target.label)", systemImage: "text.cursor")
                        }
                        if target.provider.isAgent {
                        Button {
                            model.reveal(target)
                            target.type("Explain what \(node.path) does and how it fits with the files it uses and the ones that use it. ")
                        } label: {
                            Label("Ask \(target.provider.shortName) to explain it", systemImage: "questionmark.bubble")
                        }
                        }
                    }
                    if let change {
                        Button { model.openDiff(change, in: map.folder) } label: { Label("Show the diff", systemImage: "plusminus") }
                    }
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: full)) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)]) } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                }
                .buttonStyle(.borderless)
                .font(.mono(11))
                if let pathEnd, map.graph.nodes.indices.contains(pathEnd) {
                    let route = routeNodes(map)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(route.isEmpty ? "NO PATH TO \(map.graph.nodes[pathEnd].name.uppercased())" : "PATH · \(route.count - 1) STEPS")
                            .font(.mono(9.5, .semibold)).foregroundStyle(Palette.muted)
                        ForEach(Array(route.enumerated()), id: \.offset) { step, node in
                            HStack(spacing: 6) {
                                Text(step == 0 ? "●" : "↳").font(.mono(10)).foregroundStyle(Palette.faint)
                                Text(map.graph.nodes[node].name).font(.mono(10.5)).foregroundStyle(Palette.cream).lineLimit(1)
                            }
                        }
                    }
                }
                Text("Cluster: \(map.clusterNames[map.cluster[index]])").font(.mono(10)).foregroundStyle(Palette.muted)
                neighborList("Uses", map.uses[index], map)
                neighborList("Used by", map.usedBy[index], map)
            }
            .padding(14)
        }
        .background(Palette.panel)
    }

    private func neighborList(_ title: String, _ indices: [Int], _ map: ProjectMap) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title.uppercased()) · \(indices.count)").font(.mono(9.5, .semibold)).foregroundStyle(Palette.muted)
            if indices.isEmpty {
                Text("nothing").font(.mono(10.5)).foregroundStyle(Palette.faint)
            }
            ForEach(indices.sorted { map.graph.nodes[$0].name < map.graph.nodes[$1].name }, id: \.self) { other in
                Button { selected = other } label: {
                    HStack(spacing: 6) {
                        Circle().fill(color(map, other)).frame(width: 6, height: 6)
                        Text(map.graph.nodes[other].name).font(.mono(10.5)).foregroundStyle(Palette.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(map.graph.nodes[other].path)
            }
        }
    }

    // MARK: - Helpers

    private func color(_ map: ProjectMap, _ index: Int) -> Color {
        let group = colorBy == "clusters" ? map.cluster[index] : map.groupOf[index]
        return group < Self.groupColors.count ? Self.groupColors[group] : Self.otherColor
    }

    /// The chain from the selected file to the ⇧-clicked one.
    private func routeNodes(_ map: ProjectMap) -> [Int] {
        guard let selected, let pathEnd else { return [] }
        return GraphAnalysis.path(from: selected, to: pathEnd, nodes: map.graph.nodes.count,
                                  edges: map.graph.edges.map { ($0.from, $0.to) }) ?? []
    }

    /// Top left: the hubs and the surprising links, each a click away.
    private func insights(_ map: ProjectMap) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("HUBS").font(.mono(9.5, .semibold)).foregroundStyle(Palette.muted)
            ForEach(map.hubs.prefix(5), id: \.node) { hub in
                Button { selected = hub.node; pathEnd = nil } label: {
                    HStack(spacing: 6) {
                        Circle().fill(color(map, hub.node)).frame(width: 7, height: 7)
                        Text(map.graph.nodes[hub.node].name).font(.mono(10.5)).foregroundStyle(Palette.text).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(hub.degree)").font(.mono(9.5)).foregroundStyle(Palette.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(map.graph.nodes[hub.node].path): \(hub.degree) links")
            }
            if !map.bridges.isEmpty {
                Text("SURPRISING LINKS").font(.mono(9.5, .semibold)).foregroundStyle(Palette.muted).padding(.top, 6)
                ForEach(Array(map.bridges.prefix(4).enumerated()), id: \.offset) { _, bridge in
                    Button { selected = bridge.0; pathEnd = bridge.1 } label: {
                        HStack(spacing: 4) {
                            Text(map.graph.nodes[bridge.0].name).foregroundStyle(Palette.text)
                            Text("→").foregroundStyle(Palette.faint)
                            Text(map.graph.nodes[bridge.1].name).foregroundStyle(Palette.text)
                        }
                        .font(.mono(10))
                        .lineLimit(1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("A link between two clusters that rarely touch: \(map.clusterNames[map.cluster[bridge.0]]) and \(map.clusterNames[map.cluster[bridge.1]])")
                }
            }
            Text("⇧-click a second one for the way between them").font(.mono(9)).foregroundStyle(Palette.faint).padding(.top, 4)
        }
        .padding(12)
        .frame(width: 256, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.cardRim, lineWidth: 1))
    }

    /// Files the app's agents touched, in the color of the (last) one that did.
    private func touchedColors(_ map: ProjectMap) -> [String: Color] {
        guard let changes = model.changes[map.folder] else { return [:] }
        let prefix = map.folder.hasPrefix(changes.root + "/") ? String(map.folder.dropFirst(changes.root.count + 1)) + "/" : ""
        var result: [String: Color] = [:]
        for (path, ids) in changes.touchedBy where prefix.isEmpty || path.hasPrefix(prefix) {
            guard let session = model.allSessions.last(where: { ids.contains($0.id) }) else { continue }
            result[String(path.dropFirst(prefix.count))] = session.provider.swiftColor
        }
        return result
    }

    private func searchMatches(_ map: ProjectMap) -> Set<Int>? {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return nil }
        return Set(map.graph.nodes.indices.filter { map.graph.nodes[$0].path.lowercased().contains(query) })
    }

    private func selectFirstMatch() {
        guard let map = model.projectMap, let first = searchMatches(map)?.min(by: { map.graph.nodes[$0].path.count < map.graph.nodes[$1].path.count }) else { return }
        selected = first
    }

    /// Layout space to the view: fit the box, then the user's zoom and pan.
    struct Transform {
        let scale: CGFloat
        let offset: CGPoint

        init(bounds: CGRect, size: CGSize, zoom: CGFloat, pan: CGSize) {
            let fit = min(size.width / max(1, bounds.width), size.height / max(1, bounds.height))
            scale = fit * zoom
            offset = CGPoint(x: size.width / 2 - bounds.midX * scale + pan.width, y: size.height / 2 - bounds.midY * scale + pan.height)
        }

        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + offset.x, y: p.y * scale + offset.y) }
    }
}

/// Elastic damped-spring spiderweb physics for the 2D project map: hovering a file
/// gently tugs its neighbors along their silk threads and parts nearby unrelated nodes;
/// dragging a file pulls the web elastically and springs back smoothly on release.
@MainActor
final class WebPhysics: ObservableObject {
    private var offsets: [CGSize] = []
    private var velocities: [CGSize] = []
    private var lastTick: TimeInterval = 0
    private(set) var isSettled = true

    func currentPoint(index: Int, base: CGPoint) -> CGPoint {
        guard offsets.indices.contains(index) else { return base }
        return CGPoint(x: base.x + offsets[index].width, y: base.y + offsets[index].height)
    }

    func currentProjected(base: [ProjectMapView.Camera.Projected]) -> [ProjectMapView.Camera.Projected] {
        guard offsets.count == base.count else { return base }
        return base.indices.map { i in
            let p = base[i]
            return ProjectMapView.Camera.Projected(
                point: CGPoint(x: p.point.x + offsets[i].width, y: p.point.y + offsets[i].height),
                depth: p.depth, factor: p.factor)
        }
    }

    func displaced(base: [ProjectMapView.Camera.Projected], now: TimeInterval, map: ProjectMap,
                   pointer: CGPoint?, hovered: Int?, draggedNode: Int?, dragOffset: CGSize) -> [ProjectMapView.Camera.Projected] {
        let count = base.count
        if offsets.count != count {
            offsets = Array(repeating: .zero, count: count)
            velocities = Array(repeating: .zero, count: count)
            lastTick = now
        }
        let dt = lastTick == 0 ? (1.0 / 60.0) : min(1.0 / 24.0, max(1.0 / 120.0, now - lastTick))
        lastTick = now

        // Precompute neighbor rings for the active node so the spiderweb tugs organically.
        let active = draggedNode ?? hovered
        var ring1 = Set<Int>()
        var ring2 = Set<Int>()
        if let active, active < count {
            for n in map.uses[active] { ring1.insert(n) }
            for n in map.usedBy[active] { ring1.insert(n) }
            ring1.remove(active)
            if draggedNode != nil {
                for n in ring1 where n < count {
                    for m in map.uses[n] { if m != active && !ring1.contains(m) { ring2.insert(m) } }
                    for m in map.usedBy[n] { if m != active && !ring1.contains(m) { ring2.insert(m) } }
                }
            }
        }

        let stiffness: CGFloat = 155
        let damping: CGFloat = 15
        var maxEnergy: CGFloat = 0

        for i in 0..<count {
            var target = CGSize.zero
            let bp = base[i].point

            if let draggedNode, draggedNode < count {
                if i == draggedNode {
                    // Direct grab: instant tactile tracking with zero lag.
                    offsets[i] = dragOffset
                    velocities[i] = .zero
                    maxEnergy = max(maxEnergy, abs(dragOffset.width) + abs(dragOffset.height))
                    continue
                } else if ring1.contains(i) {
                    target = CGSize(width: dragOffset.width * 0.30, height: dragOffset.height * 0.30)
                } else if ring2.contains(i) {
                    target = CGSize(width: dragOffset.width * 0.11, height: dragOffset.height * 0.11)
                } else if let pointer {
                    let dx = bp.x - pointer.x, dy = bp.y - pointer.y
                    let dist = hypot(dx, dy)
                    if dist > 1, dist < 150 {
                        let push = pow(1 - dist / 150, 2) * 9
                        target = CGSize(width: dx / dist * push, height: dy / dist * push)
                    }
                }
            } else if let pointer {
                if let hovered, hovered < count {
                    let hp = base[hovered].point
                    if i == hovered {
                        // Gentle magnetic lift toward cursor.
                        let dx = pointer.x - hp.x, dy = pointer.y - hp.y
                        let dist = hypot(dx, dy)
                        if dist > 0.5 {
                            let pull = min(4.5, dist * 0.25)
                            target = CGSize(width: dx / dist * pull, height: dy / dist * pull)
                        }
                    } else if ring1.contains(i) {
                        // Connected neighbors gently tug inward along the silk thread.
                        let dx = hp.x - bp.x, dy = hp.y - bp.y
                        let dist = hypot(dx, dy)
                        if dist > 16 {
                            let tug = min(7.5, dist * 0.055)
                            target = CGSize(width: dx / dist * tug, height: dy / dist * tug)
                        }
                    } else {
                        // Unrelated nearby nodes breathe gently outward to clear space around the web.
                        let dx = bp.x - pointer.x, dy = bp.y - pointer.y
                        let dist = hypot(dx, dy)
                        if dist > 1, dist < 145 {
                            let push = pow(1 - dist / 145, 2) * 11
                            target = CGSize(width: dx / dist * push, height: dy / dist * push)
                        }
                    }
                } else {
                    // Gliding over empty web: subtle spiderweb ripple around the pointer.
                    let dx = bp.x - pointer.x, dy = bp.y - pointer.y
                    let dist = hypot(dx, dy)
                    if dist > 1, dist < 110 {
                        let push = pow(1 - dist / 110, 2) * 7
                        target = CGSize(width: dx / dist * push, height: dy / dist * push)
                    }
                }
            }

            let ax = (target.width - offsets[i].width) * stiffness - velocities[i].width * damping
            let ay = (target.height - offsets[i].height) * stiffness - velocities[i].height * damping
            velocities[i].width += ax * dt
            velocities[i].height += ay * dt
            offsets[i].width += velocities[i].width * dt
            offsets[i].height += velocities[i].height * dt

            let energy = abs(offsets[i].width - target.width) + abs(offsets[i].height - target.height)
                + abs(velocities[i].width) * 0.1 + abs(velocities[i].height) * 0.1
            if energy > maxEnergy { maxEnergy = energy }
        }

        if pointer == nil && draggedNode == nil && maxEnergy < 0.08 {
            for i in 0..<count {
                offsets[i] = .zero
                velocities[i] = .zero
            }
            isSettled = true
        } else {
            isSettled = false
        }

        return currentProjected(base: base)
    }
}

/// Mouse-wheel and two-finger scroll over the map zoom it.
struct ScrollZoom: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    final class View: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopListening()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                self.onScroll?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8))
                return nil
            }
        }

        override func removeFromSuperview() {
            stopListening()
            super.removeFromSuperview()
        }

        /// Removes the monitor exactly once. Removing the same one a second time
        /// (which this view used to do when closing the map) crashes the app.
        private func stopListening() {
            guard let monitor else { return }
            self.monitor = nil
            NSEvent.removeMonitor(monitor)
        }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: View, context: Context) { nsView.onScroll = onScroll }
}

/// The project map in small, at the top of the panel's Changes: where in
/// the project the changes are, and what your agents are touching. Click
/// for the full map.
struct MiniMap: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovering = false

    var body: some View {
        let folder = model.selectedFolder
        Group {
            if let map = model.projectMap, map.folder == folder, !map.graph.nodes.isEmpty {
                let changed = model.changesByWorkspacePath(folder)
                let touched = touchedFiles(map)
                TimelineView(.animation(minimumInterval: 1 / 12, paused: touched.isEmpty)) { context in
                    let pulse = 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 3)
                    Canvas { graphics, size in
                        let transform = ProjectMapView.Transform(bounds: map.bounds, size: size, zoom: 1, pan: .zero)
                        for edge in map.graph.edges {
                            var path = Path()
                            path.move(to: transform.point(map.positions[edge.from]))
                            path.addLine(to: transform.point(map.positions[edge.to]))
                            graphics.stroke(path, with: .color(Palette.muted.opacity(0.12)), lineWidth: 0.5)
                        }
                        for (index, node) in map.graph.nodes.enumerated() {
                            let center = transform.point(map.positions[index])
                            let lit = changed[node.file] != nil
                            let radius: CGFloat = lit ? 3 : 1.6
                            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                            if let glow = touched[node.file] {
                                graphics.fill(Path(ellipseIn: rect.insetBy(dx: -3 - 2 * pulse, dy: -3 - 2 * pulse)), with: .color(glow.opacity(0.35 + 0.25 * pulse)))
                            }
                            graphics.fill(Path(ellipseIn: rect), with: .color(lit ? Palette.warning : Palette.muted.opacity(0.55)))
                        }
                    }
                }
            } else {
                Text(model.mapBuilding ? "Reading the project…" : "Map of the project")
                    .font(.mono(10)).foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 110)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.background))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(hovering ? Palette.accent.opacity(0.5) : Palette.border))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(hovering ? Palette.cream : Palette.faint).padding(6)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.openProjectMap() }
        .help("Where the changes are in the project (ringed) and what agents touch (glowing). Click for the full map (\(Keys.map.label)).")
        .onAppear {
            if model.projectMap?.folder != folder { model.buildProjectMap(folder) }
        }
    }

    private func touchedFiles(_ map: ProjectMap) -> [String: Color] {
        guard let changes = model.changes[map.folder] else { return [:] }
        let prefix = map.folder.hasPrefix(changes.root + "/") ? String(map.folder.dropFirst(changes.root.count + 1)) + "/" : ""
        var result: [String: Color] = [:]
        for (path, ids) in changes.touchedBy where prefix.isEmpty || path.hasPrefix(prefix) {
            guard let session = model.allSessions.last(where: { ids.contains($0.id) }) else { continue }
            result[String(path.dropFirst(prefix.count))] = session.provider.swiftColor
        }
        return result
    }
}

extension AppModel {
    /// Opens the map on `path` (relative to the repository root that git reports).
    func showOnMap(_ change: FileChange, in folder: String) {
        let root = changes[folder]?.root ?? folder
        let prefix = folder.hasPrefix(root + "/") ? String(folder.dropFirst(root.count + 1)) + "/" : ""
        let relative = change.path.hasPrefix(prefix) ? String(change.path.dropFirst(prefix.count)) : change.path
        openChange = nil
        openProjectMap()
        mapFocus = relative
    }
}
