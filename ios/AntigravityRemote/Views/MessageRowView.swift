import SwiftUI
import UIKit

struct MessageRowView: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.isUser { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 8) {
                if !message.thoughts.isEmpty {
                    DisclosureGroup("Reasoning") {
                        Text(message.thoughts)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }

                if !message.steps.isEmpty {
                    DisclosureGroup("Activity (\(message.steps.count))") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(message.steps) { step in
                                StepRow(step: step)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }

                if !message.text.isEmpty {
                    markdownText(message.text)
                        .textSelection(.enabled)
                }

                if let usage = message.usage, !message.isUser {
                    Text("\(usage.totalTokens) tokens")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(bubbleBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(message.isUser ? 0.28 : 0.18), lineWidth: 0.75)
            )
            .contextMenu {
                Button {
                    UIPasteboard.general.string = message.text
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
            }

            if !message.isUser { Spacer(minLength: 28) }
        }
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if message.isUser {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.thinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                )
        } else {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }

    private func markdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

struct StreamingMessageRow: View {
    let text: String
    let thoughts: String
    let steps: [AgentStep]

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Antigravity is working…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if !thoughts.isEmpty {
                    DisclosureGroup("Reasoning") {
                        Text(thoughts)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }

                if !steps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(steps) { step in
                            StepRow(step: step)
                        }
                    }
                }

                if !text.isEmpty {
                    Text(text)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
            )

            Spacer(minLength: 28)
        }
    }
}

private struct StepRow: View {
    let step: AgentStep

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle.dotted")
                .foregroundStyle(step.isDone ? .green : .secondary)
                .font(.caption)

            VStack(alignment: .leading, spacing: 2) {
                Text(step.displayTitle)
                    .font(.caption.weight(.medium))
                if !step.detail.isEmpty {
                    Text(step.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
    }
}
