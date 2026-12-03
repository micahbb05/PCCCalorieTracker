// Calorie Tracker 2026

import SwiftUI

extension ContentView {

    // MARK: - Share extension imports

    /// Runs an item handed over by the share extension through the Smart Log photo / text flow.
    /// With no id (app foregrounded without a deep link), picks up the newest pending import, if any.
    func processSmartLogImport(id: String?) {
        guard hasCompletedOnboarding, !isAIFoodPhotoLoading, !isAITextLoading else { return }
        let item: SmartLogImportItem?
        if let id {
            item = SmartLogImportInbox.take(id: id) ?? SmartLogImportInbox.takeNewestPending()
        } else {
            item = SmartLogImportInbox.takeNewestPending()
        }
        guard let item else { return }
        runSmartLogImport(item)
    }

    func runSmartLogImport(_ item: SmartLogImportItem) {
        openAddDestination(.aiPhoto)
        if !item.images.isEmpty {
            analyzeAIFoodPhotos(item.images)
        } else if let text = item.text {
            aiMealTextInput = text
            analyzeAITextMeal()
        }
    }

    // MARK: - Detected nutrition screenshot card

    var nutritionScreenshotSection: some View {
        Section {
            nutritionScreenshotCard
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var nutritionScreenshotCard: some View {
        let detector = nutritionScreenshotDetector
        HStack(alignment: .center, spacing: 14) {
            nutritionScreenshotThumbnail

            VStack(alignment: .leading, spacing: 3) {
                switch detector.state {
                case .idle:
                    EmptyView()
                case let .analyzing(_, imageCount):
                    Text("Nutrition screenshot found")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(imageCount > 1 ? "Reading \(imageCount) screenshots…" : "Reading screenshot…")
                            .font(.caption)
                            .foregroundStyle(textSecondary)
                    }
                case let .ready(result, _, _):
                    Text(result.items.count == 1 ? "1 food ready to log" : "\(result.items.count) foods ready to log")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Text(result.items.map(\.name).joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                        .lineLimit(2)
                case .failed:
                    Text("Couldn't read that screenshot")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Text("Tap Retry to try again.")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }
            }

            Spacer(minLength: 0)

            switch detector.state {
            case .ready:
                Button("Review") {
                    reviewDetectedNutritionScreenshot()
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .font(.subheadline.weight(.semibold))
            case .failed:
                Button("Retry") {
                    detector.retry(portionMeasurementPreference: aiPortionMeasurementPreference)
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .font(.subheadline.weight(.semibold))
            default:
                EmptyView()
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    detector.dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(surfaceSecondary.opacity(0.9)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss screenshot suggestion")
        }
        .padding(14)
        .cardStyle(surface: surfacePrimary, stroke: accent.opacity(0.28))
    }

    @ViewBuilder
    private var nutritionScreenshotThumbnail: some View {
        let thumbnail: UIImage? = {
            switch nutritionScreenshotDetector.state {
            case .idle: return nil
            case let .analyzing(image, _): return image
            case let .ready(_, image, _): return image
            case let .failed(_, image, _): return image
            }
        }()
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accent.opacity(0.12))
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: 44, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func reviewDetectedNutritionScreenshot() {
        guard case let .ready(result, _, _) = nutritionScreenshotDetector.state else { return }
        nutritionScreenshotDetector.dismiss()
        handleAIFoodPhotoResult(result)
        Haptics.selection()
    }
}
