import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = FocusViewModel()

    var body: some View {
        FocusHomeView(viewModel: viewModel)
    }
}
