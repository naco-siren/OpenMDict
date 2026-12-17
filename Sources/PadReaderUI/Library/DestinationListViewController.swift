//
//  DestinationListViewController.swift
//  PadReaderUI
//
//  The app's destinations as a list of their own, for a layout without the
//  sidebar's section of them, such as a tab of a phone layout.
//
//  Why: the list and the sidebar show the same values, so a place has one
//  name, one symbol and one position wherever it is offered.
//

#if os(iOS)
import UIKit

/// A list of destinations. An app subclasses it to say which there are.
@MainActor
open class DestinationListViewController: UIViewController {

    /// The rows, in order, each value once. Read when the view loads and
    /// each time a scene becomes active.
    open var destinations: [SidebarDestination] { [] }

    /// Called after a tap on a row, which is not kept selected.
    public var onSelect: ((SidebarDestination) -> Void)?

    private let listTitle: String
    private let selection = EntryListSelection()
    private var collectionView: UICollectionView!
    private(set) var dataSource: UICollectionViewDiffableDataSource<Int, SidebarDestination>!

    /// - Parameter title: The list's title.
    public init(title: String) {
        listTitle = title
        super.init(nibName: nil, bundle: nil)
        selection.onSelectItem = { [weak self] indexPath in
            guard let self, let destination = dataSource.itemIdentifier(for: indexPath) else { return }
            onSelect?(destination)
        }
    }

    /// Not supported: a list is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    open override func viewDidLoad() {
        super.viewDidLoad()

        title = listTitle
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .always

        setUpCollectionView()
        applySnapshot()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSceneActivation),
            name: UIScene.didActivateNotification,
            object: nil
        )
    }

    /// Whether a place is offered can depend on something the user changed
    /// outside the app, such as a switch in Settings, so the destinations
    /// are read again.
    @objc private func handleSceneActivation() {
        sceneDidActivate()
        applySnapshot()
    }

    /// Called when a scene becomes active, before the destinations are read
    /// again.
    open func sceneDidActivate() {}

    private func setUpCollectionView() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.headerMode = .none
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = selection
        view.addSubview(collectionView)

        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, SidebarDestination> {
            cell, _, destination in
            var content = cell.defaultContentConfiguration()
            content.text = destination.title
            content.image = UIImage(systemName: destination.symbol)
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) {
            collectionView, indexPath, destination in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: destination)
        }
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, SidebarDestination>()
        snapshot.appendSections([0])
        snapshot.appendItems(destinations)
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}
#endif
