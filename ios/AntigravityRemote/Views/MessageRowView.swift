import SwiftUI
import UIKit

struct MessageRowView: View {
    let message: ChatMessage
    @State private var didCopy = false

    var body: some View {
        if message.isUser {
            userMessageView
        } else {
            assistantMessageView
        }
    }

    // MARK: - User Prompt (Clean Solid Native Pill, No Glassmorphism)

    private var userMessageView: some View {
        HStack {
            Spacer(minLength: 48)

            Text(message.text)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Color(uiColor: .secondarySystemFill),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = message.text
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
        }
    }

    // MARK: - Assistant Response (Full-Width Editorial Agentic Layout)

    private var assistantMessageView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.thoughts.isEmpty || !message.steps.isEmpty {
                AgenticActivityStack(
                    thoughts: message.thoughts,
                    steps: message.steps,
                    isLive: false
                )
            }

            if !message.text.isEmpty {
                MarkdownBlockView(text: message.text)
            }

            // Subtle Claude-style footer action row
            HStack(spacing: 14) {
                if !message.text.isEmpty {
                    Button {
                        UIPasteboard.general.string = message.text
                        didCopy = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            didCopy = false
                        }
                    } label: {
                        Label(
                            didCopy ? "Copied" : "Copy",
                            systemImage: didCopy ? "checkmark" : "doc.on.doc"
                        )
                        .labelStyle(.iconOnly)
                        .font(.footnote)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Copy Response")
                }

                if message.status == "cancelled" {
                    Label("Stopped", systemImage: "stop.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let usage = message.usage, usage.totalTokens > 0 {
                    Text(formatTokenCount(usage.totalTokens))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contextMenu {
            Button {
                UIPasteboard.general.string = message.text
            } label: {
                Label("Copy Response", systemImage: "doc.on.doc")
            }
        }
    }

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1000 {
            return String(format: "%.1fk tokens", Double(count) / 1000.0)
        }
        return "\(count) tokens"
    }
}

// MARK: - Live Streaming Turn (Matches Assistant Editorial Layout)

struct StreamingMessageRow: View {
    let text: String
    let thoughts: String
    let steps: [AgentStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !thoughts.isEmpty || !steps.isEmpty {
                AgenticActivityStack(
                    thoughts: thoughts,
                    steps: steps,
                    isLive: true
                )
            } else if text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Thinking…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if !text.isEmpty {
                MarkdownBlockView(text: text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

// MARK: - Collapsible Agentic Activity Cards (Solid Native Surfaces)

private struct AgenticActivityStack: View {
    let thoughts: String
    let steps: [AgentStep]
    let isLive: Bool

    @State private var isThoughtsExpanded = false
    @State private var isStepsExpanded = false

    private var activeStep: AgentStep? {
        steps.last(where: { !$0.isDone }) ?? steps.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !thoughts.isEmpty {
                DisclosureGroup(isExpanded: $isThoughtsExpanded) {
                    Text(thoughts)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    HStack(spacing: 6) {
                        if isLive && steps.isEmpty {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "brain")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Text(isLive && steps.isEmpty ? "Thinking…" : "Thought process")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.5)
                )
            }

            if !steps.isEmpty {
                DisclosureGroup(isExpanded: $isStepsExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(steps) { step in
                            StepRow(step: step)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    HStack(spacing: 6) {
                        if isLive {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Text(stepsSummaryTitle)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .tint(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(uiColor: .separator).opacity(0.45), lineWidth: 0.5)
                )
            }
        }
        .onAppear {
            if isLive {
                isStepsExpanded = !steps.isEmpty
            }
        }
    }

    private var stepsSummaryTitle: String {
        if isLive, let current = activeStep {
            return "Running \(current.displayTitle)…"
        }
        let noun = steps.count == 1 ? "step" : "steps"
        return "Completed \(steps.count) \(noun)"
    }
}

private struct StepRow: View {
    let step: AgentStep

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if step.isDone {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
                    .padding(.top, 2)
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(step.displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)

                if !step.detail.isEmpty {
                    Text(step.detail)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
