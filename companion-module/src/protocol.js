// The parts of the module that don't depend on Companion.

/** Splits a stream of text into lines. */
export class LineReader {
	#rest = ''
	#decoder = new TextDecoder()

	push(chunk) {
		this.#rest += this.#decoder.decode(chunk, { stream: true })
		const lines = this.#rest.split('\n')
		this.#rest = lines.pop()
		return lines.filter((line) => line.trim() !== '')
	}
}

export function clock(seconds) {
	if (seconds === undefined || seconds === null) return ''
	const s = Math.max(0, Math.floor(seconds))
	const pad = (n) => String(n).padStart(2, '0')
	const h = Math.floor(s / 3600)
	const m = Math.floor(s / 60) % 60
	return h > 0 ? `${h}:${pad(m)}:${pad(s % 60)}` : `${m}:${pad(s % 60)}`
}

export const variableDefinitions = [
	{ variableId: 'status', name: 'Status (Recording, Ready, No video, Offline)' },
	{ variableId: 'elapsed', name: 'Time recorded' },
	{ variableId: 'remaining', name: 'Time until the schedule stops recording' },
	{ variableId: 'service', name: 'Name of the service being recorded' },
	{ variableId: 'next_name', name: 'Next service: name' },
	{ variableId: 'next_time', name: 'Next service: day and time' },
	{ variableId: 'next_skipped', name: 'Next service: is it skipped (Yes/No)' },
	{ variableId: 'alert', name: 'Most important warning' },
	{ variableId: 'video_format', name: 'Incoming video format' },
	{ variableId: 'audio_level', name: 'Sound level (dBFS)' },
	{ variableId: 'free_hours', name: 'Hours of recording that fit on the disk' },
	{ variableId: 'title', name: 'Sermon title' },
	{ variableId: 'speaker', name: 'Speaker' },
	{ variableId: 'scripture', name: 'Scripture' },
]

export function statusText(state) {
	if (!state) return 'Offline'
	if (state.recording) return state.waitingForVideo ? 'Waiting for video' : 'Recording'
	return state.videoOK ? 'Ready' : 'No video'
}

/** `state` is null while disconnected. */
export function variableValues(state) {
	const s = state ?? {}
	const next = s.nextStart
		? new Date(s.nextStart * 1000).toLocaleString([], { weekday: 'short', hour: 'numeric', minute: '2-digit' })
		: ''
	return {
		status: statusText(state),
		elapsed: s.recording ? clock(s.elapsedSeconds) : '',
		remaining: clock(s.remainingSeconds),
		service: s.serviceName ?? '',
		next_name: s.nextName ?? '',
		next_time: next,
		next_skipped: state ? (s.nextSkipped ? 'Yes' : 'No') : '',
		alert: s.alertText ?? '',
		video_format: s.videoFormat ?? '',
		audio_level: s.audioLevel ?? '',
		free_hours: s.freeHours ?? '',
		title: s.title ?? '',
		speaker: s.speaker ?? '',
		scripture: s.scripture ?? '',
	}
}

export const feedbackTests = {
	recording: (s) => !!s?.recording,
	warning: (s) => !!s && s.alertLevel !== 'none',
	critical: (s) => s?.alertLevel === 'critical',
	no_video: (s) => !!s && !s.videoOK,
	no_sound: (s) => !!s && !s.audioOK,
	next_skipped: (s) => !!s?.nextSkipped,
	ending_soon: (s, minutes) => !!s?.recording && s.remainingSeconds !== undefined && s.remainingSeconds <= minutes * 60,
	offline: (s) => !s,
}
