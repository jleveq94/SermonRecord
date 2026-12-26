## Church Community Builder (Pushpay ChMS)

Shows events from your church calendar in Companion variables. It only reads. It never changes anything in Church Community Builder.

### Set up

1. In Church Community Builder, go to **Settings > API** and choose **Create API User**. You need to be a Master Administrator or have permission to edit system-wide settings.
2. On the **Services** tab, tick `public_calendar_listing`. Tick `attendance_profiles` too if you want attendance. Leave the rest off.
3. Here, enter your church address, such as `yourchurch.ccbchurch.com`, and that API user's username and password.

This is not your own login. Companion keeps the password in its settings and in exports, so don't share those.

Only events that are approved and public in Church Community Builder appear. To show only services, enter words from their names in the filter, such as `service, worship`.

Event times are your church's local time, so the computer running Companion must be set to the same time zone.

### Variables

Type them like this, using your connection's name: `$(ccb:next_name)`

| Variables | What they show |
| --- | --- |
| `now_name`, `now_remaining` | The event on now, and the time left |
| `next_name`, `next_date`, `next_time`, `next_countdown` | The next event |
| `now_` or `next_` with `date`, `time`, `end_time`, `location`, `group`, `leader`, `description` | More about either one |
| `event_1_name` to `event_5_name`, also `_date`, `_time`, `_location` | The next five events |
| `today_count` | Number of events today |
| `attendance_name`, `attendance_date`, `attendance_topic`, `attendance_head_count`, `attendance_attendees` | The latest attendance in the past two weeks, if turned on |
| `last_updated`, `api_calls_today`, `api_daily_limit` | About the connection |

They work anywhere Companion accepts variables, such as another connection's title or text action. To send a title by itself whenever it changes, add a trigger for when `next_name` changes.

### Look up a value

The action **Look up a value** reads one value into its own variable. Tick the service it uses for your API user first. For example, to read the first answer of a form's last response into `$(ccb:lookup_sermon)`:

- Variable name: `sermon`
- Service: `form_responses`
- Parameters: `form_id=267`
- Value: `form_responses.form_response.last.answers.answer_value.1`

The value is the path to it in the [API's answer](https://docs.pushpay.io/chms-v1/reference). Numbers count from 1, and `last` is the last one in the list. If the path is wrong, Companion's log says which names it can use.

The variable is empty until the action runs, and again after Companion restarts. Use a trigger to run it when Companion starts or at set times.

Be careful with people's details: anyone who can see a button or screen can see what's on it.

### If it doesn't connect

| Status | What to do |
| --- | --- |
| Authentication failure | Check the API username and password. |
| Needs the service public_calendar_listing | Tick it for the API user, under **Services**. |
| Attendance: no permission | Tick `attendance_profiles`, or turn attendance off here. |
| Check the church address | Use the address you see when signed in to Church Community Builder. |
| Query limit reached | Update less often. The limit resets the next day. |

If an update fails, the last information stays and the preset buttons turn gray.
