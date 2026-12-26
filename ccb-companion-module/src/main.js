import { InstanceBase, InstanceStatus, combineRgb, runEntrypoint } from '@companion-module/base'
import {
	UPCOMING, CCBError, apiUsage, calendarEvents, churchName, currentEvent, dayString, findValue, latestAttendance, lookupParameters,
	lookupServices, lookupVariable, nameFilter, request, upcomingEvents, variableDefinitions, variableValues,
} from './ccb.js'

const WHITE = combineRgb(255, 255, 255)
const BLACK = combineRgb(0, 0, 0)
const GREEN = combineRgb(0, 110, 0)
const AMBER = combineRgb(255, 190, 0)
const GREY = combineRgb(60, 60, 60)

const MINUTE = 60000
const ATTENDANCE_DAYS = 14

class ChurchCommunityBuilderInstance extends InstanceBase {
	data = {}
	failed = true
	session = null // Ends when the settings change, so that late answers are dropped
	refreshTimer = null
	clockTimer = null
	refreshing = false
	failures = 0
	sent = {}
	shownFeedbacks = ''
	lookups = new Map() // action id: variable

	async init(config) {
		this.setActionDefinitions(this.actions())
		this.setFeedbackDefinitions(this.feedbacks())
		this.setPresetDefinitions(this.presets())
		this.defineVariables()
		await this.configUpdated(config)
	}

	async configUpdated(config) {
		this.stop()
		this.config = config
		this.data = {}
		this.failed = true
		this.failures = 0
		this.setPresetDefinitions(this.presets())
		this.clockTimer = setInterval(() => this.show(), 1000)
		this.show()

		this.church = churchName(config.church)
		if (!this.church) return this.updateStatus(InstanceStatus.BadConfig, 'Enter your church address, such as yourchurch.ccbchurch.com')
		if (!config.username || !config.password) return this.updateStatus(InstanceStatus.BadConfig, 'Enter the API username and password')
		this.updateStatus(InstanceStatus.Connecting)
		this.session = new AbortController()
		void this.refresh() // Not awaited: Companion gives up on a module that is slow to start
	}

	async destroy() {
		this.stop()
	}

	stop() {
		this.session?.abort()
		this.session = null
		this.refreshing = false
		clearTimeout(this.refreshTimer)
		clearInterval(this.clockTimer)
	}

	getConfigFields() {
		return [
			{
				type: 'static-text', id: 'about', width: 12, label: 'API user',
				value: 'In Church Community Builder, open Settings > API and create an API user just for Companion. Under Services, tick only public_calendar_listing, and attendance_profiles if you want attendance. Companion keeps this password in its settings and exports.',
			},
			{ type: 'textinput', id: 'church', label: 'Church address (yourchurch.ccbchurch.com)', width: 12, default: '' },
			{ type: 'textinput', id: 'username', label: 'API username', width: 6, default: '' },
			{ type: 'textinput', id: 'password', label: 'API password', width: 6, default: '' },
			{ type: 'textinput', id: 'filter', label: 'Only events with these words in the name, separated by commas (empty for all)', width: 12, default: '' },
			{ type: 'number', id: 'days', label: 'Days to look ahead', width: 4, default: 14, min: 1, max: 60 },
			{ type: 'number', id: 'interval', label: 'Update every (minutes)', width: 4, default: 15, min: 5, max: 1440 },
			{ type: 'dropdown', id: 'clock', label: 'Clock', width: 4, default: '12', choices: [{ id: '12', label: '1:30 PM' }, { id: '24', label: '13:30' }] },
			{ type: 'checkbox', id: 'attendance', label: 'Also get the latest attendance', width: 12, default: false },
		]
	}

	// Getting information

	call(service, parameters, signal) {
		return request({ church: this.church, username: this.config.username, password: this.config.password }, service, parameters, signal)
	}

	async refresh() {
		if (!this.session || this.refreshing) return
		const { signal } = this.session
		this.refreshing = true
		clearTimeout(this.refreshTimer)
		const interval = Math.max(5, Number(this.config.interval) || 15) * MINUTE
		let wait = interval
		try {
			const now = new Date()
			const matches = nameFilter(this.config.filter)
			// Starts yesterday, to include an event that runs past midnight.
			const calendar = await this.call('public_calendar_listing', { date_start: dayString(now, -1), date_end: dayString(now, Number(this.config.days) || 14) }, signal)
			const data = { ...this.data, events: calendarEvents(calendar, matches), updated: new Date() }
			let warning = null
			if (this.config.attendance) {
				try {
					const response = await this.call('attendance_profiles', { start_date: dayString(now, -ATTENDANCE_DAYS), end_date: dayString(now) }, signal)
					data.attendance = latestAttendance(response, matches)
				} catch (error) {
					warning = `Attendance: ${error.message}`
				}
			}
			try {
				data.usage = apiUsage(await this.call('api_status', {}, signal)) // Doesn't count towards the daily limit
			} catch (error) {
				this.log('debug', `API usage: ${error.message}`)
			}
			if (signal.aborted) return
			this.data = data
			this.failed = false
			this.failures = 0
			if (warning) this.log('warn', warning)
			this.updateStatus(warning ? InstanceStatus.UnknownWarning : InstanceStatus.Ok, warning)
		} catch (error) {
			if (signal.aborted) return
			// The last known information stays, so that titles don't go blank.
			this.failed = true
			this.log('error', error.message)
			this.updateStatus(error.kind === 'login' ? InstanceStatus.AuthenticationFailure : InstanceStatus.ConnectionFailure,
				error.kind === 'permission' ? `The API user needs the service public_calendar_listing` : error.message)
			if (error.kind === 'busy') wait = error.retryAfter * 1000
			else if (!error.kind || error.kind === 'failed') wait = Math.min(interval, MINUTE * 2 ** this.failures++)
		} finally {
			if (!signal.aborted) {
				this.refreshing = false
				this.refreshTimer = setTimeout(() => this.refresh(), wait)
				this.show()
			}
		}
	}

	async lookUp(action, context) {
		if (!this.session) return this.log('warn', 'Finish the connection settings first')
		const { signal } = this.session
		const { service, path } = action.options
		const variable = this.addLookup(action)
		if (!variable) return this.log('warn', 'Give the variable a name')
		if (!lookupServices.includes(service)) return this.log('warn', `${service} can't be used here`)
		try {
			const parameters = lookupParameters(await context.parseVariablesInString(action.options.parameters ?? ''))
			const value = findValue(await this.call(service, parameters, signal), path ?? '')
			if (!signal.aborted) this.setVariableValues({ [variable]: value })
		} catch (error) {
			if (signal.aborted) return
			const message = error instanceof CCBError && error.kind === 'permission' ? `the API user needs the service ${service}` : error.message
			this.log('error', `Lookup "${variable}": ${message}`)
		}
	}

	addLookup(action) {
		const variable = action.options.name?.trim() ? lookupVariable(action.options.name) : null
		if (this.lookups.get(action.id) !== variable) {
			if (variable) this.lookups.set(action.id, variable)
			else this.lookups.delete(action.id)
			this.defineVariables()
		}
		return variable
	}

	// Showing it

	defineVariables() {
		const lookups = [...new Set(this.lookups.values())].sort()
		this.setVariableDefinitions([...variableDefinitions, ...lookups.map((variableId) => ({ variableId, name: `Lookup: ${variableId.slice(7)}` }))])
	}

	show() {
		const now = new Date()
		const values = variableValues(this.data, now, this.config.clock === '24')
		const changed = Object.fromEntries(Object.entries(values).filter(([id, value]) => this.sent[id] !== value))
		if (Object.keys(changed).length) this.setVariableValues(changed)
		this.sent = values

		// "Starts soon" depends on the minutes left, so check once a minute as well as when something changes.
		const next = upcomingEvents(this.data.events ?? [], now)[0]
		const shown = [this.failed, values.now_name, values.now_time, next ? Math.ceil((next.start - now) / MINUTE) : ''].join('|')
		if (shown !== this.shownFeedbacks) {
			this.shownFeedbacks = shown
			this.checkFeedbacks()
		}
	}

	actions() {
		return {
			refresh: { name: 'Update now', options: [], callback: async () => this.refresh() },
			lookup: {
				name: 'Look up a value',
				description: 'Reads one value from Church Community Builder into a variable. Each press uses one API request.',
				options: [
					{ type: 'textinput', id: 'name', label: 'Variable name (it starts with lookup_)', default: '' },
					{ type: 'dropdown', id: 'service', label: 'Service', default: 'event_profile', choices: lookupServices.map((id) => ({ id, label: id })) },
					{ type: 'textinput', id: 'parameters', label: 'Parameters, such as id=7', default: '', useVariables: true },
					{ type: 'textinput', id: 'path', label: 'Value, such as events.event.name', default: '' },
				],
				subscribe: (action) => void this.addLookup(action),
				unsubscribe: (action) => {
					if (this.lookups.delete(action.id)) this.defineVariables()
				},
				callback: async (action, context) => this.lookUp(action, context),
			},
		}
	}

	feedbacks() {
		const events = () => this.data.events ?? []
		return {
			event_now: {
				type: 'boolean', name: 'An event is on now', defaultStyle: { bgcolor: GREEN, color: WHITE }, options: [],
				callback: () => currentEvent(events(), new Date()) !== null,
			},
			starts_soon: {
				type: 'boolean', name: 'Next event starts soon', defaultStyle: { bgcolor: AMBER, color: BLACK },
				options: [{ type: 'number', id: 'minutes', label: 'Minutes before', default: 10, min: 1, max: 1440 }],
				callback: (feedback) => {
					const next = upcomingEvents(events(), new Date())[0]
					return next !== undefined && next.start - Date.now() <= feedback.options.minutes * MINUTE
				},
			},
			offline: {
				type: 'boolean', name: 'Information is out of date', description: 'The last update failed', defaultStyle: { bgcolor: GREY, color: WHITE }, options: [],
				callback: () => this.failed,
			},
		}
	}

	presets() {
		const value = (id) => `$(${this.label}:${id})`
		const offline = { feedbackId: 'offline', options: {}, style: { bgcolor: GREY, color: WHITE } }
		const soon = { feedbackId: 'starts_soon', options: { minutes: 10 }, style: { bgcolor: AMBER, color: BLACK } }
		const preset = (category, name, text, feedbacks = [], actionId = null) => ({
			type: 'button',
			category,
			name,
			style: { text, size: 'auto', color: WHITE, bgcolor: BLACK },
			steps: [{ down: actionId ? [{ actionId, options: {} }] : [], up: [] }],
			feedbacks: [...feedbacks, offline],
		})
		const upcoming = {}
		for (let number = 1; number <= UPCOMING; number++) {
			upcoming[`event_${number}`] = preset('Upcoming', `Upcoming event ${number}`, `${value(`event_${number}_name`)}\\n${value(`event_${number}_date`)}\\n${value(`event_${number}_time`)}`)
		}
		return {
			now: preset('Events', 'On now', `Now\\n${value('now_name')}`, [{ feedbackId: 'event_now', options: {}, style: { bgcolor: GREEN, color: WHITE } }]),
			now_remaining: preset('Events', 'Time left', `Ends in\\n${value('now_remaining')}`),
			next: preset('Events', 'Next event', `${value('next_name')}\\n${value('next_time')}`, [soon]),
			countdown: preset('Events', 'Countdown', `Starts in\\n${value('next_countdown')}`, [soon]),
			attendance: preset('Events', 'Latest attendance', `${value('attendance_name')}\\n${value('attendance_head_count')}`),
			refresh: preset('Connection', 'Update now', `Update CCB\\n${value('last_updated')}`, [], 'refresh'),
			...upcoming,
		}
	}
}

runEntrypoint(ChurchCommunityBuilderInstance, [])
