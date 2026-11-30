import UIKit

/// The tip is anchored at the acquisition coordinate. The full view is the touch target.
final class PhotoPinView: UIControl {
    private let rim = UIView()
    private let photo = UIImageView()
    private let fallback = UIImageView(image: UIImage(systemName: "mappin"))
    private let tip = CAShapeLayer()
    private let countLabel = UILabel()
    private let largeCount = UILabel()
    private var imageData: Data?
    private var displayedCount: Int?
    var onContact: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        bounds = CGRect(x: 0, y: 0, width: 52, height: 54)
        isAccessibilityElement = true
        accessibilityTraits = .button

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
        let pointer = UIBezierPath()
        pointer.move(to: CGPoint(x: 19, y: 41))
        pointer.addLine(to: CGPoint(x: 26, y: 52))
        pointer.addLine(to: CGPoint(x: 33, y: 41))
        pointer.close()
        tip.path = pointer.cgPath
        layer.addSublayer(tip)

        rim.frame = CGRect(x: 4, y: 1, width: 44, height: 44)
        rim.layer.cornerRadius = 22
        rim.isUserInteractionEnabled = false
        addSubview(rim)
        photo.frame = CGRect(x: 3, y: 3, width: 38, height: 38)
        photo.layer.cornerRadius = 19
        photo.clipsToBounds = true
        photo.contentMode = .scaleAspectFill
        photo.backgroundColor = UIColor(GalleryTheme.surface)
        rim.addSubview(photo)
        fallback.tintColor = UIColor(GalleryTheme.onAccent)
        fallback.contentMode = .scaleAspectFit
        fallback.frame = CGRect(x: 9, y: 9, width: 20, height: 20)
        photo.addSubview(fallback)
        largeCount.frame = photo.frame
        largeCount.layer.cornerRadius = 19
        largeCount.clipsToBounds = true
        largeCount.backgroundColor = UIColor(GalleryTheme.accent)
        largeCount.textColor = UIColor(GalleryTheme.onAccent)
        largeCount.textAlignment = .center
        largeCount.font = .monospacedDigitSystemFont(ofSize: 17, weight: .bold)
        largeCount.adjustsFontSizeToFitWidth = true
        rim.addSubview(largeCount)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        countLabel.textAlignment = .center
        countLabel.textColor = UIColor(GalleryTheme.onAccent)
        countLabel.backgroundColor = UIColor(GalleryTheme.accent)
        countLabel.layer.cornerRadius = 10
        countLabel.clipsToBounds = true
        countLabel.layer.borderWidth = 1.5
        addSubview(countLabel)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: PhotoPinView, _) in
            view.updateRim()
        }
        updateRim()
    }

    required init?(coder: NSCoder) { nil }

    func configure(image bytes: Data?, count: Int, label: String) {
        guard count != displayedCount || accessibilityLabel != label || bytes != imageData else { return }
        if displayedCount == nil || bytes != imageData {
            imageData = bytes
            photo.image = bytes.flatMap { UIImage(data: $0) }
            fallback.isHidden = photo.image != nil
            photo.backgroundColor = UIColor(photo.image == nil ? GalleryTheme.accent : GalleryTheme.surface)
        }
        displayedCount = count
        largeCount.isHidden = count < 6
        largeCount.text = String(count)
        countLabel.isHidden = count < 2 || count >= 6
        countLabel.text = count > 99 ? "99+" : String(count)
        let width = max(20, ceil(countLabel.intrinsicContentSize.width) + 8)
        countLabel.frame = CGRect(x: 52 - width, y: 0, width: width, height: 20)
        accessibilityLabel = label
        accessibilityHint = count > 1 ? "Shows these souvenirs." : "Shows the souvenir preview."
        updateRim()
    }

    override var isSelected: Bool {
        didSet { if oldValue != isSelected { updateRim() } }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        onContact?(true)
        return super.beginTracking(touch, with: event)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        super.endTracking(touch, with: event)
        onContact?(false)
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        onContact?(false)
    }

    private func updateRim() {
        let color = isSelected ? UIColor(GalleryTheme.accent) : UIColor(GalleryTheme.canvas)
        rim.backgroundColor = color
        tip.fillColor = color.resolvedColor(with: traitCollection).cgColor
        countLabel.layer.borderColor = UIColor(GalleryTheme.canvas).resolvedColor(with: traitCollection).cgColor
    }
}
