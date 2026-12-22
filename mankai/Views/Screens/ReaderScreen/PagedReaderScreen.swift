//
//  PagedReaderScreen.swift
//  mankai
//
//  Created by Travis XU on 7/2/2026.
//

import Combine
import SwiftUI
import UIKit

private struct OverscrollView: View {
    @Environment(\.layoutDirection) private var layoutDirection

    let step: ReaderStep
    let orientation: NavigationOrientation
    let readingDirection: ReadingDirection
    let pageTransition: PageTransition
    let availability: ReaderChapterAvailability
    var contentSafeAreaInsets: UIEdgeInsets
    var showsContent = true

    var body: some View {
        positionedContent.padding(contentPadding).opacity(showsContent ? 1 : 0)
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }

    private var contentPadding: EdgeInsets {
        let isRightToLeft = layoutDirection == .rightToLeft
        return EdgeInsets(
            top: contentSafeAreaInsets.top,
            leading: isRightToLeft ? contentSafeAreaInsets.right : contentSafeAreaInsets.left,
            bottom: contentSafeAreaInsets.bottom,
            trailing: isRightToLeft ? contentSafeAreaInsets.left : contentSafeAreaInsets.right)
    }

    @ViewBuilder private var positionedContent: some View {
        let isCentered = availability != .available
        let content = ReaderOverscrollStatus(
            direction: direction, step: step, availability: availability, isCentered: isCentered)

        if isCentered {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if orientation == .vertical {
            content.frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: placeAtTop ? .top : .bottom)
        } else {
            content.frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: placeAtLeading ? .leading : .trailing
            )
            .padding()
        }
    }

    private var direction: ProgressArrowDirection {
        if orientation == .vertical { return step == .previous ? .up : .down }
        let pointsLeft = (step == .previous) != (readingDirection == .rightToLeft)
        return pointsLeft ? .left : .right
    }

    private var placeAtLeading: Bool {
        let placeAtLeading = direction == .right
        return pageTransition == .pageCurl ? !placeAtLeading : placeAtLeading
    }

    private var placeAtTop: Bool {
        let placeAtTop = step == .next
        return pageTransition == .pageCurl ? !placeAtTop : placeAtTop
    }
}

@MainActor private protocol ReaderPagePositioned { var pagePosition: Int { get } }

private struct ReaderPageViewport: Equatable {
    let bounds: CGRect
    let contentInsets: UIEdgeInsets
}

private final class OverscrollHostingController: UIHostingController<OverscrollView>,
    ReaderPagePositioned
{
    let pagePosition: Int

    init(pagePosition: Int, rootView: OverscrollView) {
        self.pagePosition = pagePosition
        super.init(rootView: rootView)
        safeAreaRegions = []
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class PagedReaderViewController: UIViewController, UIPageViewControllerDataSource,
    UIPageViewControllerDelegate, UIScrollViewDelegate
{
    private var renderState: ReaderRenderState
    private var configuration: ReaderRenderConfiguration
    private var actions: ReaderRenderActions

    private var pageViewController: UIPageViewController!
    private let contentPages = NSHashTable<PageContentViewController>.weakObjects()
    private let overscrollPages = NSHashTable<OverscrollHostingController>.weakObjects()
    private let pageContainerScrollView = UIScrollView()
    private let pageContainerView = UIView()
    private let overscrollIndicators = [
        ScrollOverscrollIndicatorController(isLeading: true),
        ScrollOverscrollIndicatorController(isLeading: false)
    ]
    private var overscrollPositionConstraints: [NSLayoutConstraint] = []
    private var overscrollLayoutOrientation: NavigationOrientation?
    private weak var pageTransitionScrollView: UIScrollView?
    private var pageTransitionScrollObservation: NSKeyValueObservation?
    private var pageTransitionRestingOffset: CGFloat = 0
    private var overscrollOffset: CGFloat = 0
    private var isTrackingPageTransitionOverscroll = false
    private var overscrollGestureGeneration = 0
    private var currentGroup = 0
    private var lastAppliedNavigationGeneration = -1
    private var lastReportedViewportSize = CGSize.zero

    private var pageViewport: ReaderPageViewport {
        ReaderPageViewport(bounds: view.bounds, contentInsets: configuration.contentSafeAreaInsets)
    }

    private var usesHorizontalRightToLeftNavigation: Bool {
        configuration.navigationOrientation == .horizontal
            && configuration.readingDirection == .rightToLeft
    }

    private var usesNativeDoublePage: Bool {
        configuration.pageTransition == .pageCurl
            && configuration.navigationOrientation == .horizontal
            && (configuration.prefersTwoPageGroups
                || renderState.groups.contains(where: { $0.pageIDs.count == 2 }))
    }

    private var pagesPerGroup: Int { usesNativeDoublePage ? 2 : 1 }

    init(
        state: ReaderRenderState, configuration: ReaderRenderConfiguration,
        actions: ReaderRenderActions
    ) {
        renderState = state
        self.configuration = configuration
        self.actions = actions
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupPageContainerScrollView()
        createPageViewController()

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.cancelsTouchesInView = false
        view.addGestureRecognizer(tapGesture)

        applyCurrentState()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updatePageViewports()
        if configuration.pageTransition == .scroll { updateScrollOverscrollLayout() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let viewportSize = view.bounds.size
        if viewportSize != lastReportedViewportSize, viewportSize.width > 0, viewportSize.height > 0
        {
            lastReportedViewportSize = viewportSize
            actions.viewportDidChange(viewportSize)
        }
    }

    func apply(
        state: ReaderRenderState, configuration: ReaderRenderConfiguration,
        actions: ReaderRenderActions
    ) {
        let chapterChanged = renderState.chapterID != state.chapterID
        let contentChanged = renderState.revision != state.revision
        let groupsChanged = renderState.groups != state.groups
        let backgroundChanged =
            self.configuration.matchImageBackground != configuration.matchImageBackground
        let contentInsetsChanged =
            self.configuration.contentSafeAreaInsets != configuration.contentSafeAreaInsets
        let presentationChanged =
            self.configuration.navigationOrientation != configuration.navigationOrientation
            || self.configuration.readingDirection != configuration.readingDirection
            || self.configuration.pageTransition != configuration.pageTransition
            || self.configuration.prefersTwoPageGroups != configuration.prefersTwoPageGroups

        renderState = state
        self.configuration = configuration
        self.actions = actions

        guard isViewLoaded else { return }

        if chapterChanged {
            currentGroup = 0
            resetZoom()
        }

        if presentationChanged || groupsChanged { recreatePageViewController() }

        if chapterChanged || contentChanged || presentationChanged || groupsChanged
            || backgroundChanged
        {
            applyCurrentState(
                updateVisibleGroup: chapterChanged || presentationChanged || groupsChanged)
        }

        if contentInsetsChanged {
            updatePageViewports()
            for page in overscrollPages.allObjects {
                let insets = overscrollInsets(for: page.pagePosition)
                if page.rootView.contentSafeAreaInsets != insets {
                    page.rootView.contentSafeAreaInsets = insets
                }
            }
        }

        if let command = state.navigationCommand,
            command.generation != lastAppliedNavigationGeneration
        {
            applyNavigationCommand(command)
        }

        updateScrollOverscrollIndicators()
    }

    private func updatePageViewports() {
        let viewport = pageViewport
        for page in contentPages.allObjects { page.setViewport(viewport) }
    }

    private func applyCurrentState(updateVisibleGroup: Bool = true) {
        guard !renderState.groups.isEmpty else {
            resetZoom()
            let placeholders = (0..<pagesPerGroup)
                .map { _ in
                    let placeholder = UIViewController()
                    placeholder.view.backgroundColor = .systemBackground
                    return placeholder
                }
            pageViewController.setViewControllers(
                placeholders, direction: .forward, animated: false)
            return
        }

        if renderState.pageIDs.indices.contains(renderState.currentPage) {
            let currentPageID = renderState.pageIDs[renderState.currentPage]
            if let groupIndex = renderState.groups.firstIndex(where: { $0.contains(currentPageID) })
            {
                currentGroup = groupIndex
            }
        }
        currentGroup = min(max(currentGroup, 0), renderState.groups.count - 1)

        // Prefetched pages retain their image snapshots until explicitly refreshed.
        for page in contentPages.allObjects {
            guard renderState.groups.indices.contains(page.pageIndex),
                page.pageIDs == renderState.groups[page.pageIndex].pageIDs
            else { continue }

            page.apply(
                images: images(for: renderState.groups[page.pageIndex]),
                matchImageBackground: configuration.matchImageBackground)
        }

        if updateVisibleGroup, !isShowingGroup(currentGroup) {
            showGroup(currentGroup, direction: .forward, animated: false)
        }
    }

    private func createPageViewController() {
        let orientation: UIPageViewController.NavigationOrientation =
            configuration.navigationOrientation == .vertical ? .vertical : .horizontal
        let transitionStyle: UIPageViewController.TransitionStyle =
            configuration.pageTransition == .pageCurl ? .pageCurl : .scroll
        let spineLocation: UIPageViewController.SpineLocation =
            usesNativeDoublePage ? .mid : (usesHorizontalRightToLeftNavigation ? .max : .min)
        let options: [UIPageViewController.OptionsKey: Any]? =
            transitionStyle == .pageCurl
            ? [.spineLocation: NSNumber(value: spineLocation.rawValue)] : nil
        pageViewController = UIPageViewController(
            transitionStyle: transitionStyle, navigationOrientation: orientation, options: options)
        if transitionStyle == .pageCurl { pageViewController.isDoubleSided = usesNativeDoublePage }
        pageViewController.dataSource = self
        pageViewController.delegate = self
        addChild(pageViewController)
        pageContainerView.addSubview(pageViewController.view)
        pageViewController.view.pinEdges(to: pageContainerView)

        if configuration.pageTransition == .scroll {
            updateScrollOverscrollLayout()
            setupPageTransitionOverscrollTracking()
        }
        updateScrollOverscrollIndicators()
        pageViewController.didMove(toParent: self)
        // Reserve two-finger gestures for the outer scroll view's pinch recognizer.
        for case let panGesture as UIPanGestureRecognizer in pageViewController.gestureRecognizers {
            panGesture.maximumNumberOfTouches = 1
        }
        // Use the reader's tap handler so page curl respects navigation settings.
        for case let tapGesture as UITapGestureRecognizer in pageViewController.gestureRecognizers {
            tapGesture.isEnabled = false
        }
    }

    private func setupPageContainerScrollView() {
        pageContainerScrollView.delegate = self
        pageContainerScrollView.minimumZoomScale = 1
        pageContainerScrollView.maximumZoomScale = 3
        pageContainerScrollView.panGestureRecognizer.isEnabled = false
        pageContainerScrollView.contentInsetAdjustmentBehavior = .never
        pageContainerScrollView.showsVerticalScrollIndicator = false
        pageContainerScrollView.showsHorizontalScrollIndicator = false
        view.addSubview(pageContainerScrollView)
        pageContainerScrollView.pinEdges(to: view)

        for indicator in overscrollIndicators {
            addChild(indicator)
            indicator.view.translatesAutoresizingMaskIntoConstraints = false
            pageContainerScrollView.addSubview(indicator.view)
            indicator.didMove(toParent: self)
        }

        pageContainerView.translatesAutoresizingMaskIntoConstraints = false
        pageContainerScrollView.addSubview(pageContainerView)
        let contentGuide = pageContainerScrollView.contentLayoutGuide
        let frameGuide = pageContainerScrollView.frameLayoutGuide
        NSLayoutConstraint.activate([
            pageContainerView.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            pageContainerView.leadingAnchor.constraint(equalTo: contentGuide.leadingAnchor),
            pageContainerView.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor),
            pageContainerView.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),
            pageContainerView.widthAnchor.constraint(equalTo: frameGuide.widthAnchor),
            pageContainerView.heightAnchor.constraint(equalTo: frameGuide.heightAnchor)
        ])
    }

    func viewForZooming(in _: UIScrollView) -> UIView? { pageContainerView }

    func scrollViewWillBeginZooming(_: UIScrollView, with _: UIView?) {
        setZoomPanningEnabled(true)
    }

    func scrollViewDidEndZooming(
        _ scrollView: UIScrollView, with _: UIView?, atScale scale: CGFloat
    ) { setZoomPanningEnabled(scale > scrollView.minimumZoomScale) }

    private func setZoomPanningEnabled(_ isEnabled: Bool) {
        guard pageContainerScrollView.panGestureRecognizer.isEnabled != isEnabled else { return }

        // Let the outer pan move the zoomed spread and the inner pans turn pages at fit scale.
        pageContainerScrollView.panGestureRecognizer.isEnabled = isEnabled
        pageTransitionScrollView?.panGestureRecognizer.isEnabled = !isEnabled
        for case let gesture as UIPanGestureRecognizer in pageViewController.gestureRecognizers {
            gesture.isEnabled = !isEnabled
        }
        resetPageTransitionOverscroll()
    }

    private func resetZoom() {
        pageContainerScrollView.setZoomScale(
            pageContainerScrollView.minimumZoomScale, animated: false)
        pageContainerScrollView.setContentOffset(.zero, animated: false)
        setZoomPanningEnabled(false)
    }

    private func updateScrollOverscrollLayout() {
        guard overscrollLayoutOrientation != configuration.navigationOrientation else { return }
        overscrollLayoutOrientation = configuration.navigationOrientation
        NSLayoutConstraint.deactivate(overscrollPositionConstraints)
        overscrollPositionConstraints = overscrollIndicators.flatMap {
            $0.positionConstraints(
                in: pageContainerScrollView, orientation: configuration.navigationOrientation)
        }
        NSLayoutConstraint.activate(overscrollPositionConstraints)
    }

    private func chapterAvailability(for step: ReaderStep) -> ReaderChapterAvailability {
        step == .previous ? renderState.previousChapter : renderState.nextChapter
    }

    private func step(for indicator: ScrollOverscrollIndicatorController) -> ReaderStep {
        indicator.isLeading != usesHorizontalRightToLeftNavigation ? .previous : .next
    }

    private func updateScrollOverscrollIndicators() {
        for indicator in overscrollIndicators {
            guard configuration.pageTransition == .scroll,
                !pageContainerScrollView.panGestureRecognizer.isEnabled
            else {
                indicator.view.isHidden = true
                continue
            }
            let step = step(for: indicator)
            let boundaryGroup = step == .previous ? 0 : renderState.groups.count - 1
            indicator.update(
                offset: overscrollOffset, orientation: configuration.navigationOrientation,
                step: step,
                isAtBoundary: !renderState.groups.isEmpty && currentGroup == boundaryGroup,
                availability: chapterAvailability(for: step))
        }
    }

    private func setupPageTransitionOverscrollTracking() {
        pageTransitionScrollObservation = nil
        guard configuration.pageTransition == .scroll,
            let transitionScrollView = pageViewController.view.subviews
                .compactMap({ $0 as? UIScrollView }).first
        else { return }

        pageTransitionScrollView = transitionScrollView
        transitionScrollView.panGestureRecognizer.maximumNumberOfTouches = 1
        transitionScrollView.panGestureRecognizer.addTarget(
            self, action: #selector(handlePageTransitionPan(_:)))
        pageTransitionScrollObservation = transitionScrollView.observe(
            \.contentOffset, options: [.new]
        ) { [weak self] scrollView, _ in
            Task { @MainActor in self?.updateOverscrollOffset(from: scrollView) }
        }
    }

    private func tearDownPageTransitionOverscrollTracking() {
        pageTransitionScrollObservation = nil
        pageTransitionScrollView?.panGestureRecognizer
            .removeTarget(self, action: #selector(handlePageTransitionPan(_:)))
        pageTransitionScrollView = nil
        resetPageTransitionOverscroll()
    }

    private func resetPageTransitionOverscroll(after delay: TimeInterval = 0) {
        overscrollGestureGeneration += 1
        if delay > 0 {
            let generation = overscrollGestureGeneration
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, generation == overscrollGestureGeneration else { return }
                resetPageTransitionOverscroll()
            }
        } else {
            isTrackingPageTransitionOverscroll = false
            overscrollOffset = 0
            updateScrollOverscrollIndicators()
        }
    }

    @objc private func handlePageTransitionPan(_ gesture: UIPanGestureRecognizer) {
        guard let transitionScrollView = pageTransitionScrollView else { return }

        switch gesture.state { case .began:
            overscrollGestureGeneration += 1
            isTrackingPageTransitionOverscroll = true
            pageTransitionRestingOffset =
                configuration.navigationOrientation == .vertical
                ? transitionScrollView.contentOffset.y : transitionScrollView.contentOffset.x
            overscrollOffset = 0
            updateScrollOverscrollIndicators()
            case .changed: updateOverscrollOffset(from: transitionScrollView)
            case .ended:
                updateOverscrollOffset(from: transitionScrollView)

                if let indicator = overscrollIndicators.first(where: { $0.progress >= 1 }) {
                    let requestedStep = step(for: indicator)
                    if chapterAvailability(for: requestedStep) == .available {
                        actions.requestChapterStep(requestedStep)
                    }
                }

                resetPageTransitionOverscroll(after: 0.5)
            case .cancelled, .failed: resetPageTransitionOverscroll(after: 0.5)
            default: break
        }
    }

    private func updateOverscrollOffset(from scrollView: UIScrollView) {
        guard isTrackingPageTransitionOverscroll, scrollView === pageTransitionScrollView else {
            return
        }

        let currentOffset =
            configuration.navigationOrientation == .vertical
            ? scrollView.contentOffset.y : scrollView.contentOffset.x
        overscrollOffset = currentOffset - pageTransitionRestingOffset
        updateScrollOverscrollIndicators()
    }

    private func recreatePageViewController() {
        resetZoom()
        tearDownPageTransitionOverscrollTracking()
        pageViewController.willMove(toParent: nil)
        pageViewController.view.removeFromSuperview()
        pageViewController.removeFromParent()
        createPageViewController()
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard configuration.tapNavigation else {
            actions.toggleChrome()
            return
        }

        let location = gesture.location(in: view)
        let width = view.bounds.width
        let edgeWidth = readerTapNavigationEdgeWidth(in: width)
        let isLeading = location.x < edgeWidth
        guard isLeading || location.x > width - edgeWidth else {
            actions.toggleChrome()
            return
        }

        let followsRightToLeft =
            usesHorizontalRightToLeftNavigation
            && configuration.tapNavigationBehavior == .followReadingDirection
        actions.requestGroupStep(isLeading != followsRightToLeft ? .previous : .next)
    }

    private func applyNavigationCommand(_ command: ReaderNavigationCommand) {
        guard
            let targetGroup = renderState.groups.firstIndex(where: {
                $0.contains(command.targetPageID)
            })
        else { return }

        let movesForward = (targetGroup > currentGroup) != usesHorizontalRightToLeftNavigation
        let direction: UIPageViewController.NavigationDirection = movesForward ? .forward : .reverse

        currentGroup = targetGroup
        if !isShowingGroup(targetGroup) {
            showGroup(targetGroup, direction: direction, animated: command.animated)
        }
        lastAppliedNavigationGeneration = command.generation
    }

    private func showGroup(
        _ groupIndex: Int, direction: UIPageViewController.NavigationDirection, animated: Bool
    ) {
        guard renderState.groups.indices.contains(groupIndex) else { return }
        resetZoom()
        let pages = (0..<pagesPerGroup)
            .map {
                makePageContentViewController(
                    for: groupIndex, spreadPageIndex: usesNativeDoublePage ? $0 : nil)
            }
        let orderedPages = usesHorizontalRightToLeftNavigation ? Array(pages.reversed()) : pages
        pageViewController.setViewControllers(
            orderedPages, direction: direction, animated: animated)
        resetPageTransitionOverscroll()
    }

    private func isShowingGroup(_ groupIndex: Int) -> Bool {
        let pages =
            pageViewController.viewControllers?.compactMap { $0 as? PageContentViewController }
            ?? []
        return pages.count == pagesPerGroup
            && pages.allSatisfy {
                $0.pageIndex == groupIndex && $0.pageIDs == renderState.groups[groupIndex].pageIDs
            }
    }

    private func makePageContentViewController(for groupIndex: Int, spreadPageIndex: Int? = nil)
        -> PageContentViewController
    {
        let group = renderState.groups[groupIndex]
        let page = PageContentViewController(
            pageIndex: groupIndex, pageIDs: group.pageIDs, images: images(for: group),
            readingDirection: configuration.readingDirection, viewport: pageViewport,
            matchImageBackground: configuration.matchImageBackground,
            spreadPageIndex: spreadPageIndex)
        contentPages.add(page)
        return page
    }

    private func images(for group: ReaderGroup) -> [String: ReaderImageState] {
        Dictionary(
            uniqueKeysWithValues: group.pageIDs.map { pageID in
                (pageID, renderState.images[pageID] ?? .loading)
            })
    }

    private func makeOverscrollViewController(step: ReaderStep, pagePosition: Int)
        -> UIViewController
    {
        // The next chapter hint belongs on the second leaf in reading order.
        let isFirstLeaf = pagePosition.isMultiple(of: 2)
        let showsContent = !usesNativeDoublePage || (step == .previous ? isFirstLeaf : !isFirstLeaf)
        let page = OverscrollHostingController(
            pagePosition: pagePosition,
            rootView: OverscrollView(
                step: step, orientation: configuration.navigationOrientation,
                readingDirection: configuration.readingDirection,
                pageTransition: configuration.pageTransition,
                availability: chapterAvailability(for: step),
                contentSafeAreaInsets: overscrollInsets(for: pagePosition),
                showsContent: showsContent))
        overscrollPages.add(page)
        return page
    }

    private func overscrollInsets(for pagePosition: Int) -> UIEdgeInsets {
        var insets = configuration.contentSafeAreaInsets
        if usesNativeDoublePage {
            let isLeftLeaf = pagePosition.isMultiple(of: 2) != usesHorizontalRightToLeftNavigation
            // The reader insets describe the outside edges of the spread.
            if isLeftLeaf { insets.right = 0 } else { insets.left = 0 }
        }
        return insets
    }

    func pageViewController(
        _: UIPageViewController, viewControllerBefore viewController: UIViewController
    ) -> UIViewController? { adjacentViewController(to: viewController, before: true) }

    func pageViewController(
        _: UIPageViewController, viewControllerAfter viewController: UIViewController
    ) -> UIViewController? { adjacentViewController(to: viewController, before: false) }

    private func adjacentViewController(to viewController: UIViewController, before: Bool)
        -> UIViewController?
    {
        guard let page = viewController as? ReaderPagePositioned else { return nil }

        let delta = before != usesHorizontalRightToLeftNavigation ? -1 : 1

        let newPosition = page.pagePosition + delta
        let contentPageCount = renderState.groups.count * pagesPerGroup
        if newPosition < 0 {
            guard configuration.pageTransition != .scroll else { return nil }
            guard newPosition >= -pagesPerGroup else { return nil }
            return makeOverscrollViewController(step: .previous, pagePosition: newPosition)
        }
        if newPosition >= contentPageCount {
            guard configuration.pageTransition != .scroll else { return nil }
            guard newPosition < contentPageCount + pagesPerGroup else { return nil }
            return makeOverscrollViewController(step: .next, pagePosition: newPosition)
        }
        return makePageContentViewController(
            for: newPosition / pagesPerGroup,
            spreadPageIndex: usesNativeDoublePage ? newPosition % pagesPerGroup : nil)
    }

    func pageViewController(
        _: UIPageViewController, didFinishAnimating _: Bool,
        previousViewControllers _: [UIViewController], transitionCompleted completed: Bool
    ) {
        guard completed, let visibleController = pageViewController.viewControllers?.first else {
            return
        }

        if let overscroll = visibleController as? OverscrollHostingController {
            guard chapterAvailability(for: overscroll.rootView.step) == .available else { return }
            actions.requestChapterStep(overscroll.rootView.step)
            return
        }

        guard let page = visibleController as? PageContentViewController,
            renderState.groups.indices.contains(page.pageIndex),
            let rawPage = renderState.pageIDs.firstIndex(
                of: renderState.groups[page.pageIndex].firstPageID)
        else { return }

        currentGroup = page.pageIndex
        resetPageTransitionOverscroll()
        actions.pageDidChange(rawPage)
    }
}

private final class PageImageView: UIView {
    private let imageView = UIImageView()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let errorIcon = UIImageView()
    private weak var observedImage: AppImage?
    private var imageSubscription: AnyCancellable?
    lazy var widthConstraint = widthAnchor.constraint(equalToConstant: 1)
    var onImageChange: (() -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        imageView.pinEdges(to: self)

        loadingIndicator.hidesWhenStopped = true
        if #available(iOS 18.0, *) {
            errorIcon.image = UIImage(systemName: "photo.badge.exclamationmark")
        } else {
            errorIcon.image = UIImage(systemName: "exclamationmark.circle.fill")
        }
        errorIcon.tintColor = .secondaryLabel
        errorIcon.contentMode = .scaleAspectFit
        errorIcon.isHidden = true

        let overlays: [UIView] = [loadingIndicator, errorIcon]
        for overlay in overlays {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.centerXAnchor.constraint(equalTo: centerXAnchor),
                overlay.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            errorIcon.widthAnchor.constraint(equalToConstant: 48),
            errorIcon.heightAnchor.constraint(equalToConstant: 48), widthConstraint
        ])
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ state: ReaderImageState) {
        let image: AppImage?
        imageView.isHidden = true
        loadingIndicator.stopAnimating()
        errorIcon.isHidden = true
        switch state { case .success(let loadedImage):
            image = loadedImage
            imageView.image = loadedImage.image
            imageView.isHidden = false
            case .failed:
                image = nil
                errorIcon.isHidden = false
            case .loading:
                image = nil
                loadingIndicator.startAnimating()
        }

        guard observedImage !== image else { return }
        observedImage = image
        imageSubscription = nil
        if let image {
            imageSubscription = image.$image.receive(on: DispatchQueue.main)
                .sink { [weak self] processedImage in
                    self?.imageView.image = processedImage
                    self?.onImageChange?()
                }
        }
    }
}

private final class PageContentViewController: UIViewController, ReaderPagePositioned {
    let pageIndex: Int
    let pageIDs: [String]
    private let spreadPageIndex: Int?
    private var viewport: ReaderPageViewport
    private var images: [String: ReaderImageState]
    private var matchImageBackground: Bool
    private let readingDirection: ReadingDirection

    private let contentStackView = UIStackView()
    private var firstPageBackground: UIView?
    private var contentCenterXConstraint: NSLayoutConstraint!
    private var contentCenterYConstraint: NSLayoutConstraint!
    private var contentHeightConstraint: NSLayoutConstraint!
    private var imageViews: [String: PageImageView] = [:]

    var pagePosition: Int {
        guard let spreadPageIndex else { return pageIndex }
        return pageIndex * 2 + spreadPageIndex
    }

    private var displayedPageIDs: [String] {
        if let spreadPageIndex, pageIDs.count == 2 { return [pageIDs[spreadPageIndex]] }
        return readingDirection == .rightToLeft ? Array(pageIDs.reversed()) : pageIDs
    }

    private var spansSpread: Bool {
        guard spreadPageIndex != nil, pageIDs.count == 1, let pageID = pageIDs.first,
            case .success(let image) = images[pageID]
        else { return false }
        return image.size.width > image.size.height
    }

    init(
        pageIndex: Int, pageIDs: [String], images: [String: ReaderImageState],
        readingDirection: ReadingDirection, viewport: ReaderPageViewport,
        matchImageBackground: Bool, spreadPageIndex: Int? = nil
    ) {
        self.pageIndex = pageIndex
        self.pageIDs = pageIDs
        self.images = images
        self.readingDirection = readingDirection
        self.viewport = viewport
        self.matchImageBackground = matchImageBackground
        self.spreadPageIndex = spreadPageIndex
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        updateContent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayout()
    }

    func apply(images: [String: ReaderImageState], matchImageBackground: Bool) {
        self.images = images
        self.matchImageBackground = matchImageBackground
        guard isViewLoaded else { return }
        updateContent()
    }

    func setViewport(_ viewport: ReaderPageViewport) {
        guard self.viewport != viewport else { return }
        self.viewport = viewport
        viewIfLoaded?.setNeedsLayout()
    }

    private func setupUI() {
        view.clipsToBounds = true

        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        contentStackView.axis = .horizontal
        contentStackView.distribution = .fill
        contentStackView.spacing = 0
        view.addSubview(contentStackView)

        contentCenterXConstraint = contentStackView.centerXAnchor.constraint(
            equalTo: view.centerXAnchor)
        contentCenterYConstraint = contentStackView.centerYAnchor.constraint(
            equalTo: view.centerYAnchor)
        contentHeightConstraint = contentStackView.heightAnchor.constraint(equalToConstant: 1)
        NSLayoutConstraint.activate([
            contentCenterXConstraint, contentCenterYConstraint, contentHeightConstraint
        ])

        for pageID in displayedPageIDs {
            let imageView = PageImageView()
            imageView.onImageChange = { [weak self] in self?.updateLayout() }
            imageViews[pageID] = imageView
            contentStackView.addArrangedSubview(imageView)
        }

        if contentStackView.arrangedSubviews.count == 2,
            let firstPage = contentStackView.arrangedSubviews.first
        {
            let background = UIView()
            background.translatesAutoresizingMaskIntoConstraints = false
            background.isUserInteractionEnabled = false
            view.insertSubview(background, belowSubview: contentStackView)
            NSLayoutConstraint.activate([
                background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                background.trailingAnchor.constraint(equalTo: firstPage.trailingAnchor),
                background.topAnchor.constraint(equalTo: view.topAnchor),
                background.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
            firstPageBackground = background
        }
    }

    private func updateContent() {
        for (pageID, imageView) in imageViews { imageView.apply(images[pageID] ?? .loading) }
        updateLayout()
    }

    private func updateLayout() {
        contentStackView.isHidden = spreadPageIndex == 1 && pageIDs.count == 1 && !spansSpread
        updateBackgroundColors()
        guard !pageIDs.isEmpty else { return }
        var ratios: [String: CGFloat] = [:]
        var totalRatio: CGFloat = 0

        for pageID in pageIDs {
            let ratio: CGFloat
            if case .success(let image) = images[pageID] {
                ratio = image.size.width / image.size.height
            } else {
                ratio = 1
            }
            ratios[pageID] = ratio
            totalRatio += ratio
        }

        // Prefetched leaves can have transient safe areas while UIKit turns the page.
        let viewportBounds = viewport.bounds
        let contentFrame = viewportBounds.inset(by: viewport.contentInsets)
        let availableHeight = max(contentFrame.height, 1)
        let availableWidth = max(contentFrame.width, 1)

        let imageHeight: CGFloat
        let centerX: CGFloat
        let isRightToLeft = readingDirection == .rightToLeft
        var pageOriginX: CGFloat = 0
        if let spreadPageIndex {
            let physicalPageIndex = isRightToLeft ? 1 - spreadPageIndex : spreadPageIndex
            pageOriginX = CGFloat(physicalPageIndex) * viewportBounds.width / 2
        }

        if let spreadPageIndex, pageIDs.count <= 2, !spansSpread {
            // A single portrait stays on the first leaf, the other leaf is hidden.
            let imageIndex = min(spreadPageIndex, pageIDs.count - 1)
            let selectedPageID = pageIDs[imageIndex]

            let fittingHeights = pageIDs.enumerated()
                .compactMap { index, pageID -> CGFloat? in
                    if case .success = images[selectedPageID],
                        case .loading = images[pageID] ?? .loading
                    {
                        return nil
                    }

                    let isRightPage = (index == 0) == isRightToLeft
                    let pageWidth = max(
                        isRightPage
                            ? contentFrame.maxX - viewportBounds.midX
                            : viewportBounds.midX - contentFrame.minX, 1)
                    return pageWidth / ratios[pageID, default: 1]
                }
            imageHeight = min(availableHeight, fittingHeights.min() ?? availableHeight)
            let imageWidth = imageHeight * ratios[selectedPageID, default: 1]
            let isRightPage = (imageIndex == 0) == isRightToLeft
            centerX = viewportBounds.midX + (isRightPage ? imageWidth / 2 : -imageWidth / 2)
        } else {
            imageHeight = min(availableHeight, availableWidth / totalRatio)
            let imageWidth = imageHeight * totalRatio
            // Each native leaf clips its half of a wide image spanning the spread.
            centerX = min(
                max(viewportBounds.midX, contentFrame.minX + imageWidth / 2),
                contentFrame.maxX - imageWidth / 2)
        }

        let centerY = min(
            max(viewportBounds.midY, contentFrame.minY + imageHeight / 2),
            contentFrame.maxY - imageHeight / 2)
        contentCenterXConstraint.constant = centerX - pageOriginX - view.bounds.midX
        contentCenterYConstraint.constant = centerY - view.bounds.midY
        contentHeightConstraint.constant = availableHeight

        for (pageID, imageView) in imageViews {
            imageView.widthConstraint.constant = imageHeight * ratios[pageID, default: 1]
        }
    }

    private func updateBackgroundColors() {
        guard matchImageBackground, !contentStackView.isHidden else {
            view.backgroundColor = .systemBackground
            firstPageBackground?.backgroundColor = nil
            return
        }

        let pageIDs = displayedPageIDs
        view.backgroundColor =
            readerBackgroundColor(for: pageIDs.last.flatMap { images[$0] }) ?? .systemBackground
        if let firstPageBackground {
            firstPageBackground.backgroundColor =
                readerBackgroundColor(for: pageIDs.first.flatMap { images[$0] })
                ?? .systemBackground
        }
    }
}

struct PagedReaderScreen: UIViewControllerRepresentable {
    let state: ReaderRenderState
    let configuration: ReaderRenderConfiguration
    let actions: ReaderRenderActions

    func makeUIViewController(context _: Context) -> PagedReaderViewController {
        PagedReaderViewController(state: state, configuration: configuration, actions: actions)
    }

    func updateUIViewController(_ viewController: PagedReaderViewController, context _: Context) {
        viewController.apply(state: state, configuration: configuration, actions: actions)
    }
}
