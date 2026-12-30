// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2019 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// The cell of the Media grid: a picture, a small status icon and, while selecting, a veil with a check mark.
///
/// It is built in code and laid out with frames. A dense grid creates and reuses hundreds of these cells
/// while it scrolls, and Auto Layout solving constraints for each one was most of the work on the main thread.
class NCMediaCell: UICollectionViewCell {
    let image = UIImageView()
    let imageStatus = UIImageView()

    /// The veil and the check mark of a selected cell. Most cells are never selected: made when first needed.
    private lazy var selectionVeil: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor.white.withAlphaComponent(0.2)
        view.isUserInteractionEnabled = false
        contentView.addSubview(view)
        return view
    }()
    private lazy var imageSelect: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFill
        contentView.addSubview(view)
        return view
    }()
    private var isShowingSelection = false

    var identifier: String = ""
    var date: Date?

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = .secondarySystemBackground
        clipsToBounds = true
        contentView.clipsToBounds = true

        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        imageStatus.contentMode = .scaleAspectFill

        contentView.addSubview(image)
        contentView.addSubview(imageStatus)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let bounds = contentView.bounds
        // One point over each edge: no hairline of the background shows between a picture and the next.
        image.frame = bounds.insetBy(dx: -1, dy: -1)
        imageStatus.frame = CGRect(x: 5, y: bounds.height - 15, width: 10, height: 10)

        if isShowingSelection {
            selectionVeil.frame = bounds
            imageSelect.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        image.image = nil
        imageStatus.image = nil
    }

    /// The layout decides the size of the cell: there is nothing for the cell to add.
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        layoutAttributes
    }

    func selected(_ status: Bool, color: UIColor) {
        // Nothing to hide in a cell that never showed a selection: the veil is not even made.
        guard status || isShowingSelection else {
            return
        }
        isShowingSelection = status
        selectionVeil.isHidden = !status
        imageSelect.isHidden = !status
        // Building the symbol image is costly: only when it shows.
        imageSelect.image = status ? NCImageCache.shared.getImageCheckedYes(color: color) : nil

        if status {
            setNeedsLayout()
        }
    }
}
