/**
 * [INPUT]: depends on AppKit, Combine, SwiftUI, AIProviderOAuthFlow, AIProviderOAuthService, PendingOAuthSignIn, AIProviderPreset, LocalServerProbeStatus, and L10n
 * [OUTPUT]: provides AIProviderOAuthController, AIOAuthAccountSignInCard, AIOAuthRelayAuthorizeButton, and AILiveLocalDiscoveryBanner
 * [POS]: shared UI & cancellation controller inside Features/Preferences/Components for browser 1-click OAuth/PKCE sign-in and live local server discovery banners across AIProviderPresetSheet, PreferencesCustomOCRModelSheet, and AISettingsView; adheres to Zero Hover Jitter and no-sparkles icon rules
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import Combine
import SwiftUI

@MainActor
final class AIProviderOAuthController: ObservableObject {
  @Published private(set) var activeFlow: AIProviderOAuthFlow?

  private var pendingSignIn: PendingOAuthSignIn?
  private var authTask: Task<Void, Never>?

  var isAuthorizing: Bool { activeFlow != nil }

  nonisolated deinit {}

  func cancel() {
    pendingSignIn?.cancel()
    pendingSignIn = nil
    authTask?.cancel()
    authTask = nil
    activeFlow = nil
  }

  func authorize(
    flow: AIProviderOAuthFlow,
    onSignedIn: @escaping @MainActor (String) -> Void,
    onError: @escaping @MainActor (String) -> Void
  ) {
    cancel()

    let pending: PendingOAuthSignIn
    do {
      pending = try AIProviderOAuthService.begin(flow: flow)
    } catch {
      let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      onError(msg)
      return
    }

    pendingSignIn = pending
    activeFlow = flow
    NSWorkspace.shared.open(pending.authorizeURL)

    authTask = Task { [weak self] in
      do {
        let keyOrEncoded = try await pending.finish()
        guard let self, !Task.isCancelled else { return }
        self.pendingSignIn = nil
        self.authTask = nil
        self.activeFlow = nil
        onSignedIn(keyOrEncoded)
      } catch is CancellationError {
        self?.cancel()
      } catch AIProviderOAuthError.cancelled {
        self?.cancel()
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.pendingSignIn?.cancel()
        self.pendingSignIn = nil
        self.authTask = nil
        self.activeFlow = nil
        let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        onError(msg)
      }
    }
  }
}

struct AIOAuthAccountSignInCard: View {
  let storedKey: String?
  @ObservedObject var controller: AIProviderOAuthController
  let onTriggerSignIn: () -> Void

  var body: some View {
    let credentials = AIProviderOAuthService.decodeCredentials(storedKey)

    HStack(spacing: 10) {
      if controller.isAuthorizing {
        ProgressView()
          .controlSize(.small)
        Text(L10n.Translate.oauthWaitingInBrowser)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer(minLength: 4)
        Button(L10n.Translate.oauthCancelAuthorizeButton) {
          controller.cancel()
        }
        .controlSize(.small)
      } else if let credentials {
        Circle()
          .fill(Color.green)
          .frame(width: 8, height: 8)
        Text(verbatim: L10n.Translate.oauthSignedInAs(credentials.displayLabel))
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 4)
        Button(L10n.Translate.oauthAccountReauthButton, action: onTriggerSignIn)
          .controlSize(.small)
      } else {
        Button(action: onTriggerSignIn) {
          Label(L10n.Translate.oauthAccountSignInButton, systemImage: "person.badge.key")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(credentials != nil ? Color.green.opacity(0.09) : Color.primary.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(
          credentials != nil ? Color.green.opacity(0.24) : Color.primary.opacity(0.09),
          lineWidth: 1
        )
    )
  }
}

struct AIOAuthRelayAuthorizeButton: View {
  @ObservedObject var controller: AIProviderOAuthController
  let onTriggerAuthorize: () -> Void

  var body: some View {
    if controller.isAuthorizing {
      HStack(spacing: 6) {
        ProgressView()
          .controlSize(.small)
        Button(L10n.Translate.oauthCancelAuthorizeButton) {
          controller.cancel()
        }
        .controlSize(.small)
      }
    } else {
      Button(action: onTriggerAuthorize) {
        Label(L10n.Translate.oauthWebAuthorizeButton, systemImage: "person.badge.key")
      }
      .controlSize(.small)
    }
  }
}

struct AILiveLocalDiscoveryBanner: View {
  let preset: AIProviderPreset
  let status: LocalServerProbeStatus
  let onQuickAdd: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: onQuickAdd) {
      HStack(spacing: 8) {
        Circle()
          .fill(Color.green)
          .frame(width: 8, height: 8)

        Text(
          verbatim: L10n.Translate.aiLiveLocalDiscoveryBanner(
            name: preset.name,
            modelCount: status.modelCount
          )
        )
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .lineLimit(1)

        Spacer(minLength: 6)

        Image(systemName: "plus.circle.fill")
          .font(.system(size: 13))
          .foregroundStyle(.green)
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 8)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(Color.green.opacity(isHovered ? 0.14 : 0.09))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(Color.green.opacity(isHovered ? 0.34 : 0.22), lineWidth: 1)
      )
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}
