import Combine
import OverlayCore

extension OverlayModel: ScreenMarkerSource {
    var screenMarkersPublisher: AnyPublisher<[ScreenMarker], Never> {
        $screenMarkers.eraseToAnyPublisher()
    }
}

extension OverlayModel: ManualViewerSource {
    var manualViewPublisher: AnyPublisher<ManualView?, Never> {
        $manualView.eraseToAnyPublisher()
    }

    var manualPageCount: Int? {
        manual.document?.pageCount
    }

    var manualTitle: String {
        manual.source.title
    }
}
