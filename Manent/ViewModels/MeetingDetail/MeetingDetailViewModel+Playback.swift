import Foundation
import SwiftData
import Observation
import OfflineEngineKit

extension MeetingDetailViewModel {
    public func updatePlaybackTime(_ time: TimeInterval) {
        self.playbackTime = time
        if let active = transcriptSegments.first(where: { time >= $0.startTime && time < $0.endTime }) {
            activeSegmentId = active.id
        }
    }
    
    public func beginScrubbing() {
        if isPlaying {
            playbackService?.pause()
            _isPlayingInternal = false
        }
    }
    
    public func endScrubbing() {
        loadedPlayer?.seek(to: playbackTime)
    }
    
    public func updateScrubPosition(ratio: Double) {
        let clampedRatio = max(0.0, min(1.0, ratio))
        playbackTime = clampedRatio * totalDuration
        loadedPlayer?.seek(to: playbackTime)
    }
    
    public func skipForward(seconds: Double = 15.0) {
        let target = playbackTime + seconds
        if target >= totalDuration {
            playbackTime = totalDuration
            loadedPlayer?.seek(to: totalDuration)
            if isPlaying {
                playbackService?.pause()
                _isPlayingInternal = false
            }
        } else {
            playbackTime = target
            loadedPlayer?.seek(to: target)
        }
    }
    
    public func skipBackward(seconds: Double = 15.0) {
        let target = max(0.0, playbackTime - seconds)
        playbackTime = target
        loadedPlayer?.seek(to: target)
    }
    
    public func cyclePlaybackSpeed() {
        let rates: [Float] = [1.0, 1.25, 1.5, 2.0, 0.75]
        let current = playbackRate
        if let idx = rates.firstIndex(of: current) {
            let next = rates[(idx + 1) % rates.count]
            setPlaybackRate(next)
        } else {
            setPlaybackRate(1.0)
        }
    }
    
    public func handleAudioPlaybackDidFinish() {
        playbackTime = 0.0
        loadedPlayer?.seek(to: 0.0)
        playbackService?.pause()
        _isPlayingInternal = false
    }
    
    public func filterTranscript(by query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            filteredTranscriptSegments = []
        } else {
            filteredTranscriptSegments = transcriptSegments.filter { $0.text.lowercased().contains(trimmed) }
        }
    }
    
    public func tapToSeek(segment: TranscriptSegment) {
        if meeting?.audioFileURL == nil {
            isShowingAudioMissingAlert = true
            return
        }
        let targetTime = min(segment.startTime, totalDuration)
        playbackTime = targetTime
        activeSegmentId = segment.id
        loadedPlayer?.seek(to: targetTime)
        startPlayback()
    }
    
    public func seek(to time: TimeInterval) {
        let clamped = max(0.0, min(time, totalDuration))
        playbackTime = clamped
        loadedPlayer?.seek(to: clamped)
        updatePlaybackTime(clamped)
    }
    
    public func togglePlayPause() {
        if isPlaying {
            playbackService?.pause()
            _isPlayingInternal = false
        } else {
            startPlayback()
        }
    }

    /// Starts playback and shows playing only when the player actually started; a recording that cannot be
    /// played shows the missing-audio alert instead of a play state with no sound.
    func startPlayback() {
        prepareAudio()
        guard let playbackService else {
            _isPlayingInternal = true
            return
        }
        do {
            try playbackService.play()
            _isPlayingInternal = true
        } catch {
            _isPlayingInternal = false
            isShowingAudioMissingAlert = true
        }
    }

    public func refreshPlaybackPosition() {
        guard let playbackService else { return }
        updatePlaybackTime(playbackService.currentTime)
        _isPlayingInternal = playbackService.isPlaying
    }

    public func stopPlayback() { playbackService?.pause() }
}
