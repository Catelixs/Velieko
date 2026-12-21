import AppKit

/// Everything about the clock that is drawn. All faces are our own simple
/// drawings: no watch faces or station clocks of others are copied.
struct ClockDrawing {
    struct Moment {
        var hour = 10, minute = 9, second = 36
        /// As text, in the way of this Mac.
        var time = "10:09"
        var language = "en"
    }

    let style: ClockStyle
    let moment: Moment

    private var colour: NSColor { NSColor(hex: style.colour) ?? .white }

    // MARK: - Letters

    static let weights: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    private static let managerWeights = [2, 3, 4, 5, 6, 8, 9, 10, 12]

    /// The families on this Mac. Only used here, never shipped with the app.
    static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    func font(_ size: CGFloat, _ thickness: Int) -> NSFont {
        let thickness = min(max(thickness, 0), Self.weights.count - 1), plain = NSFont.monospacedDigitSystemFont(ofSize: size, weight: Self.weights[thickness])
        let chosen: NSFont
        if let family = style.family {
            // A font can be gone, for example on another Mac.
            chosen = NSFontManager.shared.font(withFamily: family, traits: [], weight: Self.managerWeights[thickness], size: size) ?? plain
        } else {
            chosen = style.letters == .standard ? plain : plain.fontDescriptor.withDesign(style.letters.design).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        }
        // Digits of the same width: nothing jumps when the time changes.
        let even = chosen.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                                                                              NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]])
        return NSFont(descriptor: even, size: size) ?? chosen
    }

    // MARK: - The face

    /// `height` is the height of the digits. The size is without the edge around it.
    func size(_ height: CGFloat) -> CGSize { layout(height).size }

    /// Glows, thick lines and slanted letters come out of the box a little.
    func edge(_ height: CGFloat) -> CGFloat { ceil(height * (style.plate == .none ? 0.14 : 0.22)) }

    func picture(_ height: CGFloat, scale: CGFloat) -> CGImage? {
        let layout = layout(height), edge = edge(height), whole = CGRect(x: 0, y: 0, width: layout.size.width + 2 * edge, height: layout.size.height + 2 * edge)
        return Self.picture(whole.size, scale) { context in
            context.translateBy(x: edge, y: edge)
            layout.draw(context)
            context.translateBy(x: -edge, y: -edge)
            if let second = style.fadesTo.flatMap(NSColor.init(hex:)), let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colour.cgColor, second.cgColor] as CFArray, locations: nil) {
                context.setBlendMode(.sourceIn)
                context.drawLinearGradient(fade, start: CGPoint(x: 0, y: whole.maxY - edge), end: CGPoint(x: 0, y: edge), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            if style.plate != .none {
                context.setBlendMode(.destinationOver)
                context.setFillColor(NSColor(white: style.plate == .dark ? 0 : 1, alpha: 0.32).cgColor)
                let corner = style.kind.hasHands ? whole.width / 2 : min(whole.width, whole.height) * 0.18
                context.addPath(CGPath(roundedRect: whole, cornerWidth: corner, cornerHeight: corner, transform: nil))
                context.fillPath()
            }
        }
    }

    private func layout(_ height: CGFloat) -> (size: CGSize, draw: (CGContext) -> Void) {
        switch style.kind {
        case .digital:
            let font = font(height, style.thickness), size = text(moment.time, font).size()
            return (CGSize(width: ceil(size.width), height: ceil(size.height)), { draw([moment.time], font, width: size.width, height, first: -font.descender, $0) })
        case .stacked:
            return lines(moment.time.split { !$0.isNumber }.map(String.init), font(height, style.thickness), height, gap: 0.2)
        case .words:
            return lines(Self.words(moment.hour, moment.minute, moment.language), font(height * 0.6, style.thickness), height, gap: 0.26)
        case .hands, .numbers:
            let side = ceil(height * 2.1)
            return (CGSize(width: side, height: side), { dial(side, $0) })
        }
    }

    /// Lines under each other, close together: only the digits or capitals count.
    private func lines(_ lines: [String], _ font: NSFont, _ height: CGFloat, gap: CGFloat) -> (size: CGSize, draw: (CGContext) -> Void) {
        let width = ceil(lines.map { text($0, font).size().width }.max() ?? 0), space = height * 0.1
        let high = CGFloat(lines.count) * font.capHeight + CGFloat(max(lines.count - 1, 0)) * height * gap
        return (CGSize(width: width, height: ceil(high + 2 * space)), { draw(lines, font, width: width, height, first: space, step: font.capHeight + height * gap, $0) })
    }

    private func text(_ string: String, _ font: NSFont, _ extra: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
        NSAttributedString(string: string, attributes: extra.merging([.font: font, .foregroundColor: colour]) { first, _ in first })
    }

    /// `first` is where the letters of the lowest line stand.
    private func draw(_ lines: [String], _ font: NSFont, width: CGFloat, _ height: CGFloat, first: CGFloat, step: CGFloat = 0, _ context: CGContext) {
        func all(_ extra: [NSAttributedString.Key: Any]) {
            for (index, line) in lines.reversed().enumerated() {
                let string = text(line, font, extra)
                string.draw(at: CGPoint(x: (width - string.size().width) / 2, y: first + CGFloat(index) * step + font.descender))
            }
        }
        guard style.isOutlined else { return all([:]) }
        // First a thicker letter, then the letter itself out of it: only its outline stays.
        all([.strokeColor: colour, .strokeWidth: -(2.5 + Double(style.thickness) * 0.6)])
        context.setBlendMode(.destinationOut)
        all([.foregroundColor: NSColor.black])
        context.setBlendMode(.normal)
    }

    private func dial(_ side: CGFloat, _ context: CGContext) {
        let middle = CGPoint(x: side / 2, y: side / 2), thick = side * (0.012 + 0.0045 * CGFloat(style.thickness))
        func point(_ turn: Double, _ part: CGFloat) -> CGPoint { CGPoint(x: middle.x + sin(turn * 2 * .pi) * side * part, y: middle.y + cos(turn * 2 * .pi) * side * part) }
        func line(_ turn: Double, _ from: CGFloat, _ to: CGFloat, _ width: CGFloat) {
            context.setLineCap(.round)
            context.setLineWidth(width)
            context.move(to: point(turn, from))
            context.addLine(to: point(turn, to))
            guard style.isOutlined, width > side * 0.012 else { return context.strokePath() }
            context.replacePathWithStrokedPath()
            context.setLineWidth(side * 0.007)
            context.strokePath()
        }
        context.setStrokeColor(colour.cgColor)
        context.setFillColor(colour.cgColor)
        if style.kind == .numbers {
            let font = font(side * 0.115, max(style.thickness, 2))
            for hour in 1...12 {
                let string = text("\(hour)", font), size = string.size(), place = point(Double(hour) / 12, 0.425)
                string.draw(at: CGPoint(x: place.x - size.width / 2, y: place.y + font.descender - font.capHeight / 2))
            }
        } else {
            for hour in 0..<12 { line(Double(hour) / 12, hour % 3 == 0 ? 0.41 : 0.445, 0.48, thick * (hour % 3 == 0 ? 0.7 : 0.45)) }
        }
        let reach: CGFloat = style.kind == .numbers ? 0.335 : 0.39, minutes = Double(moment.minute) / 60
        line((Double(moment.hour % 12) + minutes) / 12, style.isOutlined ? 0.05 : 0, 0.235, thick * 1.25)
        line(minutes, style.isOutlined ? 0.05 : 0, reach, thick * 0.9)
        if style.showsSeconds { line(Double(moment.second) / 60, -0.07, reach + 0.03, side * 0.007) }
        let dot = thick * 1.1
        context.fillEllipse(in: CGRect(x: middle.x - dot, y: middle.y - dot, width: 2 * dot, height: 2 * dot))
    }

    // MARK: - In words

    /// To the nearest five minutes, the way people say it.
    static func words(_ hour: Int, _ minute: Int, _ language: String) -> [String] {
        let step = (minute + 2) / 5, isDutch = language == "nl", next = step == 12
        let hours = isDutch ? ["twaalf", "één", "twee", "drie", "vier", "vijf", "zes", "zeven", "acht", "negen", "tien", "elf"]
                            : ["twelve", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven"]
        let dutch = ["", "vijf over", "tien over", "kwart over", "tien voor half", "vijf voor half", "half", "vijf over half", "tien over half", "kwart voor", "tien voor", "vijf voor"]
        let english = ["", "five past", "ten past", "quarter past", "twenty past", "twenty-five past", "half past", "twenty-five to", "twenty to", "quarter to", "ten to", "five to"]
        let part = step % 12, name = hours[(hour + (next || part >= (isDutch ? 4 : 7) ? 1 : 0)) % 12]
        let lines = part == 0 ? [name, isDutch ? "uur" : "o'clock"] : [(isDutch ? dutch : english)[part], name]
        return [lines[0].prefix(1).uppercased() + lines[0].dropFirst(), lines[1]]
    }

    // MARK: - The line

    /// The date, the weather and the battery.
    func line(_ date: String, _ extras: [(symbol: String, text: String)], _ size: CGFloat) -> NSAttributedString {
        let ink = (style.dateColour.flatMap(NSColor.init(hex:)) ?? colour).withAlphaComponent(0.92), font = font(size, min(max(style.thickness, 3), 4))
        func plain(_ string: String) -> NSAttributedString { NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: ink]) }
        let whole = NSMutableAttributedString(attributedString: plain(date))
        for extra in extras {
            if whole.length > 0 { whole.append(plain("   ")) }
            let look = NSImage.SymbolConfiguration(pointSize: size * 0.86, weight: .medium).applying(.init(paletteColors: [ink]))
            if let symbol = NSImage(systemSymbolName: extra.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) {
                let sign = NSTextAttachment()
                sign.image = symbol
                sign.bounds = CGRect(x: 0, y: (font.capHeight - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height)
                whole.append(NSAttributedString(attachment: sign))
                whole.append(plain("\u{2009}"))
            }
            whole.append(plain(extra.text))
        }
        return whole
    }

    /// A text layer can show neither symbols nor outlines, so everything is a picture.
    static func picture(_ size: CGSize, _ scale: CGFloat, _ draw: (CGContext) -> Void) -> CGImage? {
        guard size.width > 0, size.height > 0, let context = CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(context)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
