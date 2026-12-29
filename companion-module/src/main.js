import { InstanceBase, InstanceStatus, Regex, TCPHelper, combineRgb, runEntrypoint } from '@companion-module/base'
import { logo, recordKey, stopKey } from './logo.js'
import { LineReader, feedbackTests, layouts, sourceChoices, variableDefinitions, variableValues } from './protocol.js'

const WHITE = combineRgb(255, 255, 255)
const BLACK = combineRgb(0, 0, 0)
const RED = combineRgb(200, 0, 0)
const GREEN = combineRgb(0, 110, 0)
const AMBER = combineRgb(255, 190, 0)
const GREY = combineRgb(60, 60, 60)
// The backgrounds of brand/companion-keys/rec and stop.
const MAROON = combineRgb(104, 31, 54)
const LIGHT_MAROON = combineRgb(121, 54, 75)

const DEFAULT_PORT = 8771
const PING_INTERVAL = 5000
const SILENCE_LIMIT = 15000

class SermonRecordInstance extends InstanceBase {
	state = null
	socket = null
	pingTimer = null
	lastHeard = 0
	wrongPasscode = false
	knownSources = ''

	async init(config) {
		this.setActionDefinitions(this.actions())
		this.setFeedbackDefinitions(this.feedbacks())
		this.setPresetDefinitions(this.presets())
		this.setVariableDefinitions(variableDefinitions)
		await this.configUpdated(config)
	}

	async configUpdated(config) {
		this.config = config
		this.connect()
	}

	async destroy() {
		this.disconnect()
	}

	getConfigFields() {
		return [
			{ type: 'textinput', id: 'host', label: "Address of the Mac running SermonRecord", width: 8, default: '127.0.0.1', regex: Regex.HOSTNAME },
			{ type: 'textinput', id: 'port', label: 'Port', width: 4, default: String(DEFAULT_PORT), regex: Regex.PORT },
			{ type: 'textinput', id: 'passcode', label: 'Passcode (if set in SermonRecord)', width: 6, default: '' },
		]
	}

	// Connection

	disconnect() {
		clearInterval(this.pingTimer)
		this.pingTimer = null
		this.socket?.destroy()
		this.socket = null
		this.setState(null)
	}

	connect() {
		this.disconnect()
		this.wrongPasscode = false
		if (!this.config.host) return this.updateStatus(InstanceStatus.BadConfig, 'Enter the address of the Mac')

		this.updateStatus(InstanceStatus.Connecting)
		// Reconnects by itself.
		const socket = new TCPHelper(this.config.host, Number(this.config.port) || DEFAULT_PORT)
		this.socket = socket
		let reader = new LineReader()

		socket.on('connect', () => {
			reader = new LineReader()
			this.lastHeard = Date.now()
			this.send({ cmd: 'hello', passcode: this.config.passcode ?? '' })
		})
		socket.on('data', (chunk) => {
			this.lastHeard = Date.now()
			for (const line of reader.push(chunk)) this.receive(line)
		})
		const lost = (message) => {
			this.setState(null)
			if (!this.wrongPasscode) this.updateStatus(InstanceStatus.ConnectionFailure, message)
		}
		socket.on('error', (error) => lost(error.message))
		socket.on('end', () => lost('SermonRecord closed the connection'))

		this.pingTimer = setInterval(() => {
			if (!socket.isConnected) return
			// A Mac that loses power never closes the connection, so notice the silence instead.
			if (Date.now() - this.lastHeard > SILENCE_LIMIT) return this.connect()
			this.send({ cmd: 'ping' })
		}, PING_INTERVAL)
	}

	send(message) {
		if (!this.socket?.isConnected) return this.log('warn', 'Not connected to SermonRecord')
		this.socket.send(JSON.stringify(message) + '\n').catch((error) => this.log('error', error.message))
	}

	receive(line) {
		let message
		try {
			message = JSON.parse(line)
		} catch {
			return this.log('warn', 'Received something that is not from SermonRecord')
		}
		switch (message.type) {
			case 'hello':
				this.wrongPasscode = false
				this.updateStatus(InstanceStatus.Ok)
				break
			case 'state':
				this.setState(message)
				break
			case 'error':
				if (message.code === 'bad_passcode') {
					this.wrongPasscode = true
					this.updateStatus(InstanceStatus.AuthenticationFailure, message.message)
				} else this.log('warn', message.message)
				break
		}
	}

	setState(state) {
		this.state = state
		// Show the sources' own names in the action and feedback menus.
		const names = JSON.stringify(state?.sources?.map((source) => source.name) ?? [])
		if (state && names !== this.knownSources) {
			this.knownSources = names
			this.setActionDefinitions(this.actions())
			this.setFeedbackDefinitions(this.feedbacks())
		}
		this.setVariableValues(variableValues(state))
		this.checkFeedbacks()
	}

	// Definitions

	actions() {
		const simple = (name, cmd) => ({ name, options: [], callback: async () => this.send({ cmd }) })
		const source = { type: 'dropdown', id: 'source', label: 'Source', default: 1, choices: sourceChoices(this.state) }
		const choose = (name, cmd, label, choices) => ({
			name,
			options: [{ type: 'dropdown', id: 'value', label, default: choices[0].id, choices }],
			callback: async (action) => this.send({ cmd, value: action.options.value }),
		})
		const pick = (name, cmd) => ({
			name,
			options: [source],
			callback: async (action) => this.send({ cmd, source: Number(action.options.source) }),
		})
		return {
			layout: choose('Set layout', 'layout', 'Layout', layouts),
			main_source: pick('Set main picture', 'main_source'),
			inset_source: pick('Set second picture', 'inset_source'),
			swap_sources: simple('Swap the two pictures', 'swap_sources'),
			inset_corner: choose('Set small picture position', 'inset_corner', 'Position', [
				{ id: 'top_left', label: 'Top left' },
				{ id: 'top_right', label: 'Top right' },
				{ id: 'bottom_left', label: 'Bottom left' },
				{ id: 'bottom_right', label: 'Bottom right' },
			]),
			inset_size: choose('Set small picture size', 'inset_size', 'Size', [
				{ id: 'small', label: 'Small' },
				{ id: 'medium', label: 'Medium' },
				{ id: 'large', label: 'Large' },
			]),
			sound_change: {
				name: 'Make the sound louder or quieter',
				options: [{ type: 'number', id: 'level', label: 'Change in dB (below 0 is quieter)', default: 1, min: -24, max: 24, step: 1 }],
				callback: async (action) => this.send({ cmd: 'sound_change', level: Math.round(Number(action.options.level)) }),
			},
			sound_level: {
				name: 'Set the sound level',
				options: [{ type: 'number', id: 'level', label: 'Level in dB (0 is unchanged)', default: 0, min: -24, max: 24, step: 1 }],
				callback: async (action) => this.send({ cmd: 'sound_level', level: Math.round(Number(action.options.level)) }),
			},
			mute: simple('Mute the sound', 'mute'),
			unmute: simple('Unmute the sound', 'unmute'),
			mute_toggle: simple('Mute or unmute the sound', 'mute_toggle'),
			record_start: simple('Start recording', 'record_start'),
			record_stop: simple('Stop recording', 'record_stop'),
			record_toggle: simple('Start or stop recording', 'record_toggle'),
			skip_next: simple('Skip the next scheduled service', 'skip_next'),
			restore_next: simple("Don't skip the next scheduled service", 'restore_next'),
			skip_next_toggle: simple('Skip or restore the next scheduled service', 'skip_next_toggle'),
			set_details: {
				name: 'Set title, speaker or scripture',
				options: [
					{
						type: 'dropdown',
						id: 'field',
						label: 'Set',
						default: 'title',
						choices: [
							{ id: 'title', label: 'Sermon title' },
							{ id: 'speaker', label: 'Speaker' },
							{ id: 'scripture', label: 'Scripture' },
						],
					},
					{ type: 'textinput', id: 'text', label: 'Text', default: '', useVariables: true },
				],
				callback: async (action, context) => {
					const text = await context.parseVariablesInString(action.options.text ?? '')
					this.send({ cmd: 'set_details', [action.options.field]: text })
				},
			},
		}
	}

	feedbacks() {
		const simple = (id, name, bgcolor, color = WHITE) => ({
			type: 'boolean',
			name,
			defaultStyle: { bgcolor, color },
			options: [],
			callback: () => feedbackTests[id](this.state),
		})
		const bySource = (id, name, bgcolor, color = WHITE) => ({
			...simple(id, name, bgcolor, color),
			options: [{ type: 'dropdown', id: 'source', label: 'Source', default: 1, choices: sourceChoices(this.state) }],
			callback: (feedback) => feedbackTests[id](this.state, feedback.options.source),
		})
		return {
			layout: {
				...simple('layout', 'Layout is', GREEN),
				options: [{ type: 'dropdown', id: 'value', label: 'Layout', default: 'pip', choices: layouts }],
				callback: (feedback) => feedbackTests.layout(this.state, feedback.options.value),
			},
			main_source: bySource('main_source', 'Source is the main picture', RED),
			inset_source: bySource('inset_source', 'Source is the second picture', AMBER, BLACK),
			source_down: bySource('source_down', 'Source has no video', GREY),
			recording: simple('recording', 'Recording', RED),
			warning: simple('warning', 'Any warning', AMBER, BLACK),
			critical: simple('critical', 'Critical warning', RED),
			no_video: simple('no_video', 'No video signal', AMBER, BLACK),
			no_sound: simple('no_sound', 'No sound', AMBER, BLACK),
			muted: simple('muted', 'Sound is muted', RED),
			next_skipped: simple('next_skipped', 'Next service is skipped', AMBER, BLACK),
			offline: simple('offline', 'SermonRecord is not connected', GREY),
			ending_soon: {
				...simple('ending_soon', 'Recording is about to stop', AMBER, BLACK),
				options: [{ type: 'number', id: 'minutes', label: 'Minutes left', default: 5, min: 1, max: 120 }],
				callback: (feedback) => feedbackTests.ending_soon(this.state, feedback.options.minutes),
			},
		}
	}

	presets() {
		const label = this.label
		const preset = (category, name, text, bgcolor, actionId, feedbacks, options = {}) => ({
			type: 'button',
			category,
			name,
			style: { text, size: '14', color: WHITE, bgcolor },
			steps: [{ down: actionId ? [{ actionId, options }] : [], up: [] }],
			feedbacks: feedbacks.map(([feedbackId, style, options = {}]) => ({ feedbackId, options, style })),
		})
		const red = { bgcolor: RED, color: WHITE }
		const amber = { bgcolor: AMBER, color: BLACK }
		const offline = ['offline', { bgcolor: GREY, color: WHITE }]
		const pictures = {}
		for (const { id, label: text } of layouts) {
			pictures[`layout_${id}`] = preset('Pictures', text, text, BLACK, 'layout', [['layout', { bgcolor: GREEN, color: WHITE }, { value: id }], offline], { value: id })
		}
		for (const number of [1, 2, 3, 4]) {
			pictures[`main_${number}`] = preset('Pictures', `Main picture: source ${number}`, `Main\\n${number}`, BLACK, 'main_source',
				[['main_source', red, { source: number }], ['source_down', { bgcolor: GREY, color: WHITE }, { source: number }], offline], { source: number })
		}
		pictures.swap = preset('Pictures', 'Swap pictures', 'Swap\\npictures', BLACK, 'swap_sources', [offline])
		// The logo with the status below it. The longest status is shortened to fit on one line.
		const logoButton = preset('Status', 'Logo and status', `$(${label}:status) == 'Waiting for video' ? 'Waiting' : $(${label}:status)`, BLACK, null, [offline])
		Object.assign(logoButton.style, { textExpression: true, alignment: 'center:bottom', png64: logo, pngalignment: 'center:top' })
		const picture = (name, png64, bgcolor, actionId, feedbacks) => {
			const button = preset('Recording', name, '', bgcolor, actionId, feedbacks)
			Object.assign(button.style, { png64, pngalignment: 'center:center', show_topbar: false })
			return button
		}
		return {
			...pictures,
			logo: logoButton,
			record: preset('Recording', 'Start or stop', `$(${label}:status)\\n$(${label}:elapsed)`, GREEN, 'record_toggle', [['no_video', amber], ['recording', red], offline]),
			start: preset('Recording', 'Start', 'Start\\nRecording', GREEN, 'record_start', [['recording', red], offline]),
			stop: preset('Recording', 'Stop', 'Stop\\nRecording', BLACK, 'record_stop', [offline]),
			start_picture: picture('Start, with picture', recordKey, MAROON, 'record_start', [['recording', { bgcolor: RED }], ['offline', { bgcolor: GREY }]]),
			stop_picture: picture('Stop, with picture', stopKey, LIGHT_MAROON, 'record_stop', [['offline', { bgcolor: GREY }]]),
			remaining: preset('Recording', 'Time left', `Stops in\\n$(${label}:remaining)`, BLACK, null, [['ending_soon', amber, { minutes: 5 }], offline]),
			louder: preset('Sound', 'Louder', `Louder\\n$(${label}:sound_level)`, BLACK, 'sound_change', [offline], { level: 1 }),
			quieter: preset('Sound', 'Quieter', `Quieter\\n$(${label}:sound_level)`, BLACK, 'sound_change', [offline], { level: -1 }),
			mute: preset('Sound', 'Mute or unmute', 'Mute\\nsound', BLACK, 'mute_toggle', [['muted', red], offline]),
			meter: preset('Sound', 'Sound meter', `Sound\\n$(${label}:audio_level) dB`, BLACK, null, [['no_sound', amber], ['muted', red], offline]),
			alert: preset('Status', 'Warnings', `$(${label}:alert)`, BLACK, null, [['warning', amber], ['critical', red], offline]),
			next: preset('Schedule', 'Next service', `Next\\n$(${label}:next_time)`, BLACK, null, [['next_skipped', amber], offline]),
			skip: preset('Schedule', 'Skip or restore next', `Skip next?\\n$(${label}:next_skipped)`, BLACK, 'skip_next_toggle', [['next_skipped', amber], offline]),
		}
	}
}

runEntrypoint(SermonRecordInstance, [])
