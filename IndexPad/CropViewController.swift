import UIKit

/// 选图后的裁剪框（对应 Android 版 `CropView`）。
///
/// 交互：拖框内移动、拖四角 / 四边缩放；框外遮罩变暗，带三分线辅助构图。
/// 显示用缩略图，坐标按原图像素换算（`cropPixelRect`）。
final class CropView: UIView {

    private enum Mode {
        case none, move, leftTop, rightTop, leftBottom, rightBottom, left, top, right, bottom
    }

    /// 显示用图片（长边已缩到 2048 以内）
    var preview: UIImage? {
        didSet {
            layoutImage()
            cropRect = imageRect
            setNeedsDisplay()
        }
    }

    /// 原图像素尺寸（裁剪坐标以它为基准）
    var pixelSize: CGSize = .zero

    private(set) var cropRect: CGRect = .zero
    private(set) var imageRect: CGRect = .zero

    private var mode: Mode = .none
    private var lastPoint: CGPoint = .zero
    private let handleR: CGFloat = 13
    private let minSize: CGFloat = 48

    /// 跟随页面深浅色（与 Android 版 `setThemeLight` 对齐）
    private var themeLight = true

    /// 遮罩色：浅色下轻一些，深色下重一点
    private var maskColor: UIColor {
        themeLight ? UIColor(white: 0, alpha: 0.333) : UIColor(white: 0, alpha: 0.667)
    }

    /// 线条 / 手柄描边色
    private var lineColor: UIColor {
        themeLight ? UIColor(white: 0.08, alpha: 1) : .white
    }

    /// 线条外的反色细描边（白底图片上也能看清边界）
    private var lineShadowColor: UIColor {
        themeLight ? UIColor(white: 1, alpha: 0.4) : UIColor(white: 0, alpha: 0.4)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isMultipleTouchEnabled = false
        applyTheme()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isOpaque = true
        isMultipleTouchEnabled = false
        applyTheme()
    }

    /// 设置明暗：只影响遮罩 / 线条 / 手柄，图片本身不改
    func setThemeLight(_ light: Bool) {
        themeLight = light
        applyTheme()
        setNeedsDisplay()
    }

    private func applyTheme() {
        backgroundColor = themeLight ? .white : .black
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let old = imageRect
        layoutImage()
        if old != imageRect {
            // 尺寸变化（首次布局 / 旋转）时把框重置为整图，与 Android 版一致
            cropRect = imageRect
            setNeedsDisplay()
        }
    }

    private func layoutImage() {
        guard let img = preview, bounds.width > 0, bounds.height > 0,
              img.size.width > 0, img.size.height > 0 else { return }
        let pad = handleR
        let availW = max(1, bounds.width - pad * 2)
        let availH = max(1, bounds.height - pad * 2)
        let scale = min(availW / img.size.width, availH / img.size.height)
        let dw = img.size.width * scale
        let dh = img.size.height * scale
        let left = (bounds.width - dw) / 2
        let top = (bounds.height - dh) / 2
        imageRect = CGRect(x: left, y: top, width: dw, height: dh)
    }

    // MARK: - 绘制

    override func draw(_ rect: CGRect) {
        guard let img = preview, imageRect.width > 0 else { return }
        img.draw(in: imageRect)

        // 框外遮罩
        maskColor.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: bounds.width, height: cropRect.minY))
        UIRectFill(CGRect(x: 0, y: cropRect.maxY, width: bounds.width,
                          height: max(0, bounds.height - cropRect.maxY)))
        UIRectFill(CGRect(x: 0, y: cropRect.minY, width: cropRect.minX, height: cropRect.height))
        UIRectFill(CGRect(x: cropRect.maxX, y: cropRect.minY,
                          width: max(0, bounds.width - cropRect.maxX), height: cropRect.height))

        // 反色细描边垫底，再画三分线 + 边框
        let shadowPath = UIBezierPath(rect: cropRect)
        shadowPath.lineWidth = 3.2
        lineShadowColor.setStroke()
        shadowPath.stroke()

        let path = UIBezierPath(rect: cropRect)
        for i in 1...2 {
            let x = cropRect.minX + cropRect.width * CGFloat(i) / 3
            path.move(to: CGPoint(x: x, y: cropRect.minY))
            path.addLine(to: CGPoint(x: x, y: cropRect.maxY))
            let y = cropRect.minY + cropRect.height * CGFloat(i) / 3
            path.move(to: CGPoint(x: cropRect.minX, y: y))
            path.addLine(to: CGPoint(x: cropRect.maxX, y: y))
        }
        path.lineWidth = 1.2
        lineColor.setStroke()
        path.stroke()

        // 四角手柄：白圆 + 主题色细描边
        let r = handleR * 0.55
        let corners = [
            CGPoint(x: cropRect.minX, y: cropRect.minY),
            CGPoint(x: cropRect.maxX, y: cropRect.minY),
            CGPoint(x: cropRect.minX, y: cropRect.maxY),
            CGPoint(x: cropRect.maxX, y: cropRect.maxY)
        ]
        let ring = UIBezierPath()
        for p in corners {
            let box = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: box).fill()
            ring.append(UIBezierPath(ovalIn: box))
        }
        ring.lineWidth = 1.4
        lineColor.setStroke()
        ring.stroke()
    }

    // MARK: - 手势

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard preview != nil, let t = touches.first else { return }
        let p = t.location(in: self)
        lastPoint = p
        mode = hitMode(at: p)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard preview != nil, mode != .none, let t = touches.first else { return }
        let p = t.location(in: self)
        apply(dx: p.x - lastPoint.x, dy: p.y - lastPoint.y)
        lastPoint = p
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        mode = .none
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        mode = .none
    }

    private func hitMode(at p: CGPoint) -> Mode {
        let t = handleR
        let nearL = abs(p.x - cropRect.minX) <= t
        let nearR = abs(p.x - cropRect.maxX) <= t
        let nearT = abs(p.y - cropRect.minY) <= t
        let nearB = abs(p.y - cropRect.maxY) <= t
        let inX = p.x >= cropRect.minX - t && p.x <= cropRect.maxX + t
        let inY = p.y >= cropRect.minY - t && p.y <= cropRect.maxY + t

        if nearL && nearT { return .leftTop }
        if nearR && nearT { return .rightTop }
        if nearL && nearB { return .leftBottom }
        if nearR && nearB { return .rightBottom }
        if nearL && inY { return .left }
        if nearR && inY { return .right }
        if nearT && inX { return .top }
        if nearB && inX { return .bottom }
        if cropRect.contains(p) { return .move }
        return .none
    }

    private func apply(dx: CGFloat, dy: CGFloat) {
        var n = cropRect
        switch mode {
        case .none:
            return
        case .move:
            n.origin.x += dx
            n.origin.y += dy
        case .left:
            n.origin.x += dx
            n.size.width -= dx
        case .top:
            n.origin.y += dy
            n.size.height -= dy
        case .right:
            n.size.width += dx
        case .bottom:
            n.size.height += dy
        case .leftTop:
            n.origin.x += dx
            n.size.width -= dx
            n.origin.y += dy
            n.size.height -= dy
        case .rightTop:
            n.size.width += dx
            n.origin.y += dy
            n.size.height -= dy
        case .leftBottom:
            n.origin.x += dx
            n.size.width -= dx
            n.size.height += dy
        case .rightBottom:
            n.size.width += dx
            n.size.height += dy
        }

        // 最小尺寸
        if n.width < minSize {
            if mode == .left || mode == .leftTop || mode == .leftBottom {
                n.origin.x = n.maxX - minSize
            }
            n.size.width = minSize
        }
        if n.height < minSize {
            if mode == .top || mode == .leftTop || mode == .rightTop {
                n.origin.y = n.maxY - minSize
            }
            n.size.height = minSize
        }

        // 夹回图片范围
        if n.minX < imageRect.minX { n.origin.x = imageRect.minX }
        if n.minY < imageRect.minY { n.origin.y = imageRect.minY }
        if n.maxX > imageRect.maxX { n.origin.x = imageRect.maxX - n.width }
        if n.maxY > imageRect.maxY { n.origin.y = imageRect.maxY - n.height }

        // 移动时整体推回
        if n.width < minSize {
            if n.minX <= imageRect.minX { n.size.width = min(imageRect.width, minSize) }
            else { n.origin.x = max(imageRect.minX, n.maxX - minSize); n.size.width = minSize }
        }
        if n.height < minSize {
            if n.minY <= imageRect.minY { n.size.height = min(imageRect.height, minSize) }
            else { n.origin.y = max(imageRect.minY, n.maxY - minSize); n.size.height = minSize }
        }

        cropRect = n
    }

    // MARK: - 结果

    /// 裁剪框对应的原图像素区域（已夹在图片范围内）
    var cropPixelRect: CGRect {
        guard imageRect.width > 0, pixelSize.width > 0, pixelSize.height > 0 else { return .zero }
        let s = pixelSize.width / imageRect.width
        var l = ((cropRect.minX - imageRect.minX) * s).rounded()
        var t = ((cropRect.minY - imageRect.minY) * s).rounded()
        var r = ((cropRect.maxX - imageRect.minX) * s).rounded()
        var b = ((cropRect.maxY - imageRect.minY) * s).rounded()
        l = max(0, min(pixelSize.width - 1, l))
        t = max(0, min(pixelSize.height - 1, t))
        r = max(l + 1, min(pixelSize.width, r))
        b = max(t + 1, min(pixelSize.height, b))
        return CGRect(x: l, y: t, width: r - l, height: b - t)
    }
}

/// 裁剪界面：完成裁剪 / 跳过裁剪 / 取消（取消 = 放弃整批）
final class CropViewController: UIViewController {

    /// 回传裁剪后的图片（跳过时为原图）
    var onFinish: ((UIImage) -> Void)?
    /// 用户走的是哪条分支：done / done-full（框≈整图）/ skip。
    /// 1.6.7 起写进诊断日志 —— 用来证明两条路径出来的是同一种编码。
    private(set) var branch = "done"
    /// 放弃整批
    var onCancel: (() -> Void)?

    private let image: UIImage
    private let index: Int
    private let total: Int
    /// 页面当前是否浅色主题（由 WebViewController 传入）
    private let light: Bool

    private let cropView = CropView()
    private let titleLabel = UILabel()
    private let hintLabel = UILabel()

    init(image: UIImage, index: Int, total: Int, light: Bool) {
        self.image = image
        self.index = index
        self.total = total
        self.light = light
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 状态栏文字颜色跟页面主题（浅色底用深字）
    override var preferredStatusBarStyle: UIStatusBarStyle { light ? .darkContent : .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 1.6.1：整块界面跟随「深色 / 浅色」——浅色纯白底 + 深字 + 黑主按钮，
        // 深色纯黑底 + 白字 + 白主按钮；不再固定为深色底 + 蓝色主按钮
        view.backgroundColor = light ? .white : .black
        cropView.setThemeLight(light)

        titleLabel.text = total > 1 ? "裁剪  \(index + 1) / \(total)" : "裁剪图片"
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = light ? UIColor(white: 0.043, alpha: 1) : UIColor(red: 0.949, green: 0.953, blue: 0.965, alpha: 1)
        titleLabel.textAlignment = .center

        hintLabel.text = "拖动方框移动，拖四角或四边缩放"
        hintLabel.font = .systemFont(ofSize: 12)
        hintLabel.textColor = light ? UIColor(red: 0.42, green: 0.447, blue: 0.502, alpha: 1)
                                     : UIColor(red: 0.651, green: 0.678, blue: 0.733, alpha: 1)
        hintLabel.textAlignment = .center

        let skip = makeButton(title: "跳过裁剪", filled: false, action: #selector(didTapSkip))
        let cancel = makeButton(title: "取消", filled: false, action: #selector(didTapCancel))
        let done = makeButton(title: "完成裁剪", filled: true, action: #selector(didTapDone))

        let row = UIStackView(arrangedSubviews: [skip, cancel, done])
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 8

        for v in [titleLabel, hintLabel, cropView, row] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            hintLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            hintLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            cropView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 10),
            cropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            cropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cropView.bottomAnchor.constraint(equalTo: row.topAnchor, constant: -10),

            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            row.heightAnchor.constraint(equalToConstant: 46)
        ])

        // 原图尺寸决定裁剪坐标；显示用缩略图
        let pixel = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        cropView.pixelSize = pixel
        cropView.preview = CropViewController.thumbnail(of: image, maxSide: 2048)
    }

    // MARK: - 按钮

    private func makeButton(title: String, filled: Bool, action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: filled ? .semibold : .medium)
        if filled {
            // 主按钮：浅色黑底白字 / 深色白底黑字（不再用蓝色）
            b.setTitleColor(light ? .white : UIColor(white: 0.043, alpha: 1), for: .normal)
            b.backgroundColor = light ? UIColor(white: 0.078, alpha: 1)
                                     : UIColor(red: 0.949, green: 0.953, blue: 0.965, alpha: 1)
        } else {
            // 次按钮：浅色浅灰底 + 深字 / 深色半透明白底 + 白字
            b.setTitleColor(light ? UIColor(white: 0.055, alpha: 1)
                                  : UIColor(red: 0.949, green: 0.953, blue: 0.965, alpha: 1), for: .normal)
            b.backgroundColor = light ? UIColor(white: 0.949, alpha: 1) : UIColor(white: 1, alpha: 0.08)
            b.layer.borderWidth = 1
            b.layer.borderColor = (light ? UIColor(white: 0.89, alpha: 1)
                                         : UIColor(white: 1, alpha: 0.20)).cgColor
        }
        b.layer.cornerRadius = 12
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    @objc private func didTapSkip() {
        branch = "skip"
        onFinish?(image)
    }

    @objc private func didTapCancel() {
        onCancel?()
    }

    @objc private func didTapDone() {
        let rect = cropView.cropPixelRect
        let full = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        // 框几乎等于整图时不必再裁一次
        if rect.width >= full.width - 0.5 && rect.height >= full.height - 0.5 {
            branch = "done-full"
            onFinish?(image)
            return
        }
        view.isUserInteractionEnabled = false
        let src = image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var out = src
            let bounds = CGRect(x: 0, y: 0, width: full.width, height: full.height)
            let r = rect.intersection(bounds)
            if r.width >= 1, r.height >= 1, let cg = src.cgImage?.cropping(to: r) {
                out = UIImage(cgImage: cg, scale: 1, orientation: .up)
            }
            DispatchQueue.main.async {
                self?.onFinish?(out)
            }
        }
    }

    // MARK: - 工具

    /// 长边不超过 maxSide 的副本（用于屏幕上显示）
    static func thumbnail(of image: UIImage, maxSide: CGFloat) -> UIImage {
        let w = image.size.width * image.scale
        let h = image.size.height * image.scale
        guard w > 0, h > 0 else { return image }
        let s = maxSide / max(w, h)
        if s >= 1 { return image }
        let size = CGSize(width: floor(w * s), height: floor(h * s))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
