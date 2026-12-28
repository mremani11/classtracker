import SwiftUI
import MapKit

/// A place chosen on the map (not yet saved).
struct PlaceDraft: Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// Map picker: search (MKLocalSearch), tap the map to drop the pin, drag the pin to fine-tune,
/// and set the radius. Never asks for permission, and reads where you are only when
/// you tap the arrow.
struct PlacePickerView: View {
    let title: String
    let radiusRange: ClosedRange<Double>
    let onDone: (PlaceDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var pin: CLLocationCoordinate2D?
    @State private var radius: Double
    @State private var position: MapCameraPosition
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var searchError = ""
    @State private var visibleRegion: MKCoordinateRegion?

    init(title: String, initial: PlaceDraft?, defaultName: String, defaultRadius: Double,
         radiusRange: ClosedRange<Double> = 50...1000, onDone: @escaping (PlaceDraft) -> Void) {
        self.title = title
        self.radiusRange = radiusRange
        self.onDone = onDone
        _name = State(initialValue: initial?.name ?? defaultName)
        _radius = State(initialValue: initial?.radius ?? defaultRadius)
        _pin = State(initialValue: initial?.coordinate)
        if let start = initial?.coordinate {
            _position = State(initialValue: .region(MKCoordinateRegion(center: start, latitudinalMeters: 800, longitudinalMeters: 800)))
        } else {
            _position = State(initialValue: .automatic)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                if !results.isEmpty { resultsList }
                map
                controls
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use this place") {
                        guard let pin else { return }
                        onDone(PlaceDraft(name: name.trimmingCharacters(in: .whitespaces), latitude: pin.latitude,
                                          longitude: pin.longitude, radius: radius))
                        dismiss()
                    }
                    .disabled(pin == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkMute)
            TextField("Search a building or address", text: $query)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
            if searching { ProgressView() }
            if TrackingEngine.shared.mayReadLocation {
                Button { Task { await goToMe() } } label: {
                    Image(systemName: "location").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(Theme.accentLine)
                .disabled(searching)
                .accessibilityLabel("Show where I am")
            }
        }
        .padding(10)
        .background(Theme.bar)
    }

    private var resultsList: some View {
        List(results, id: \.self) { item in
            Button {
                select(item)
            } label: {
                VStack(alignment: .leading) {
                    Text(item.name ?? "Result")
                    if let subtitle = item.placemark.title {
                        Text(subtitle).font(.figtree(.caption)).foregroundStyle(Theme.inkMute)
                    }
                }
            }
        }
        .listStyle(.plain)
        .frame(maxHeight: 200)
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $position) {
                if let pin {
                    MapCircle(center: pin, radius: radius)
                        .foregroundStyle(Theme.accent.opacity(0.25))
                        .stroke(Theme.accentLine, lineWidth: 1.5)
                    Annotation(name.isEmpty ? "Place" : name, coordinate: pin) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.figtree(.title))
                            .foregroundStyle(Theme.accentLine)
                            .background(Circle().fill(.white))
                            .highPriorityGesture(
                                DragGesture(coordinateSpace: .named("placeMap"))
                                    .onChanged { value in
                                        if let c = proxy.convert(value.location, from: .named("placeMap")) { self.pin = c }
                                    }
                            )
                    }
                }
            }
            .onTapGesture { point in
                if let c = proxy.convert(point, from: .local) { pin = c }
            }
            .onMapCameraChange { context in visibleRegion = context.region }
            .coordinateSpace(.named("placeMap"))
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text("Radius \(Int(radius)) m").monospacedDigit().frame(width: 120, alignment: .leading)
                Slider(value: $radius, in: radiusRange, step: 10)
            }
            Text(pin == nil ? "Tap the map (or pick a search result) to drop the pin. Drag the pin to fine-tune." :
                    String(format: "Pin at %.5f, %.5f. Drag it or tap elsewhere to move it.", pin!.latitude, pin!.longitude))
                .font(.figtree(.footnote)).foregroundStyle(Theme.inkMute)
            if !searchError.isEmpty {
                Text(searchError).font(.figtree(.footnote)).foregroundStyle(Theme.accentLine)
            }
        }
        .padding()
        .background(Theme.bar)
    }

    private func goToMe() async {
        searching = true
        searchError = ""
        defer { searching = false }
        guard let me = await TrackingEngine.shared.locationAfterTap() else {
            searchError = "Your location wasn’t found. Search, or move the map."
            return
        }
        position = .region(MKCoordinateRegion(center: me.coordinate, latitudinalMeters: 800, longitudinalMeters: 800))
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        searchError = ""
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        if let region = visibleRegion { request.region = region }
        do {
            let response = try await MKLocalSearch(request: request).start()
            results = Array(response.mapItems.prefix(10))
            if results.isEmpty { searchError = "No results." }
        } catch {
            results = []
            // Nothing found comes as an error too.
            searchError = (error as? MKError)?.code == .placemarkNotFound ? "No results."
                : "The search didn’t work. Check your connection, or tap the place on the map."
        }
    }

    private func select(_ item: MKMapItem) {
        let c = item.placemark.coordinate
        pin = c
        if let n = item.name, !n.isEmpty { name = n }
        results = []
        position = .region(MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600))
    }
}
