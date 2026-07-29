import SwiftUI
import AppKit
import CadenceKit

/// The whole setup story on one surface: what is done, what is not, what each
/// one buys, and a button that does it.
///
/// Setup used to be four terminal commands, two of which printed something to
/// paste somewhere else. Anything that can be done for the user is done here.
struct SetupView: View {
    static let windowID = "setup"

    @State private var status = SetupStatus.none
    @State private var working: SetupStep?
    @State private var problem: String?
    @State private var copiedHook = false

    private let service = SetupService()

    /// The CLI shipped inside this bundle, which is what hooks and agents call.
    /// Not the app binary - those are different files, and on a case-insensitive
    /// disk they cannot even share a directory.
    private var bundledCLI: String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/cadence").path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            VStack(alignment: .leading, spacing: 0) {
                ForEach(SetupStep.allCases, id: \.self) { step in
                    stepRow(step)
                    if step != SetupStep.allCases.last { Divider().padding(.leading, 44) }
                }
            }

            Divider()
            footer
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refresh)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(status.summary)
                .font(.title3.weight(.semibold))
            Text("Cadence fills its own board from the branches you check out.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    // MARK: Rows

    private func stepRow(_ step: SetupStep) -> some View {
        let done = status.isDone(step)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15))
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                .frame(width: 16)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(step.title)
                        .font(.body.weight(.medium))
                    if !step.isRequired {
                        Text("OPTIONAL")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(step.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Steps we cannot do for you say what to run instead of
                // offering a button that would not work.
                if !done, let hint = step.manualHint {
                    Text(hint)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 8)

            if working == step {
                ProgressView().controlSize(.small)
            } else if !done {
                // Prominent only for what we can actually do; the others are a
                // quieter "check again" once you have installed the tool.
                if step.isSelfServe {
                    Button(step.actionTitle) { perform(step) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Button(step.actionTitle) { perform(step) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button(copiedHook ? "Copied" : "Copy Claude Code hook") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    SetupService.claudeHookSnippet(binaryPath: bundledCLI), forType: .string)
                copiedHook = true
            }
            .controlSize(.small)
            .help("Paste into the PostToolUse array in ~/.claude/settings.json")

            Spacer()

            if status.isUsable {
                Label("Board is live", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: Actions

    private func refresh() {
        status = service.status(binaryPath: bundledCLI)
    }

    private func perform(_ step: SetupStep) {
        problem = nil
        working = step
        let cli = bundledCLI
        Task.detached(priority: .userInitiated) {
            let service = SetupService()
            var failure: String?
            do {
                switch step {
                case .cli: try service.link(binaryPath: cli)
                case .gitHooks: try service.installHooks(binaryPath: cli)
                case .agentRule: try service.installAgentRule()
                case .pullRequests, .assistant:
                    // Nothing to install on someone's behalf; the button just
                    // re-checks after they have installed the tool themselves.
                    break
                }
            } catch let error as SetupService.SetupError {
                failure = message(for: error)
            } catch {
                failure = "That did not work. \(error.localizedDescription)"
            }
            let captured = failure
            await MainActor.run {
                problem = captured
                working = nil
                refresh()
            }
        }
    }

    /// Errors say what happened and what to do, in the interface's voice.
    private nonisolated func message(for error: SetupService.SetupError) -> String {
        switch error {
        case .hooksPathTakenBy(let path):
            return "Your global core.hooksPath already points at \(path). "
                 + "Cadence will not replace it. Move those hooks under "
                 + "~/.cadence/githooks, or unset core.hooksPath first."
        case .couldNotWrite(let path):
            return "Could not write to \(path). Check permissions on that folder."
        case .nothingToLink:
            return "The command line tool is missing from this app bundle. "
                 + "Rebuild with ./build.sh."
        }
    }
}
