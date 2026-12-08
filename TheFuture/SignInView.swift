import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var auth: GoogleAuth
    @State private var errorMessage: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "calendar")
                .font(.system(size: 56, weight: .light))
            Text("The Future")
                .font(.largeTitle.weight(.semibold))
            Text("Connect your Google account to see your calendars.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.dimmedText)
            Spacer()

            if auth.clientID == nil {
                Text("Add your Google OAuth client ID to Config.xcconfig, then rebuild.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            } else {
                Button {
                    Task { await signIn() }
                } label: {
                    Text("Continue with Google")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(working)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
    }

    private func signIn() async {
        working = true
        defer { working = false }
        errorMessage = nil
        do {
            try await auth.signIn()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // User closed the sheet.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
