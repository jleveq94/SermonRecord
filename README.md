<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/logo-wide-on-dark.svg">
  <img src="brand/logo-wide-on-light.svg" alt="SermonRecord" width="420">
</picture>

# SermonRecord

A simple Mac app that records one video feed on a schedule, made for church volunteers. Runs on Apple Silicon and Intel Macs with macOS 14 or later.

## Install

1. On GitHub, open the latest [release](https://github.com/jleveq94/SermonRecord/releases) and download **SermonRecord.dmg**. Open it and drag **SermonRecord** onto **Applications**. The disk image also has a readme and the Companion modules.
2. In the same window, double-click **Allow SermonRecord to Open**. The app isn't notarized by Apple, so macOS blocks it after a download, and this clears that block for SermonRecord only. macOS blocks the helper itself the first time too: go to **System Settings > Privacy & Security**, choose **Open Anyway**, and it does the rest.

   If you'd rather use Terminal, this does the same thing without any prompts:

   ```bash
   xattr -dr com.apple.quarantine /Applications/SermonRecord.app && open /Applications/SermonRecord.app
   ```
3. Install the software for your video source:
   - Blackmagic: [Desktop Video](https://www.blackmagicdesign.com/support/family/capture-and-playback)
   - NDI: [NDI Tools](https://ndi.video/tools/)

To update later, open **SermonRecord > Settings > Updates**. It says whether there is a newer version and downloads its disk image. Quit SermonRecord, then do steps 1 and 2 again and choose **Replace**. Your recordings, settings and schedule stay as they are.

## Set up once

- **SermonRecord > Settings > Video**: choose the source, size and quality, and turn on **Open SermonRecord when this Mac starts**.
- **Settings > Sound**: keep the sound that comes with the video, or choose a sound device on the Mac, such as Dante Virtual Soundcard or an audio interface, and its channels. With a Blackmagic device you can also choose which channels of the SDI signal to use. macOS then asks for permission to use the microphone, and may ask again after an update. Clap in front of the camera to check that sound and picture match, and adjust **Sound timing** if they don't. Then set the **Level** while people speak and sing: loud parts should reach yellow, but not stay in red. **Reduce low rumble** takes out air conditioning and bumped microphones. Under **Listen**, choose headphones to hear exactly what is recorded, a moment later.
- **Settings > Files**: choose where recordings go and, if you like, a backup folder. **Even out the volume** brings trimmed videos and audio files to the volume that podcast and video services use (-16 LUFS).
- **Schedule** tab: add your weekly services.
- **Lighting** tab: set up the lights and the camera, one step at a time. See below.

The Mac must be switched on, logged in and running the app. SermonRecord keeps it from going to sleep by itself, but a laptop with its lid closed still sleeps.

## Planning Center

SermonRecord can read [Planning Center Services](https://www.planningcenter.com/services) to record at the planned service times and to fill in the sermon title, speaker and scripture. It never changes anything in Planning Center.

1. In **Settings > Integrations**, choose **Planning Center**, open the link and create a Personal Access Token. The token gives the same access as signing in, so use an account that can only view plans.
2. Copy the **Client ID** and **Secret** into SermonRecord and choose **Connect**. They are kept in the Mac's keychain. macOS may ask for permission to use them after an update: choose **Always Allow**.
3. Choose your service types, and how many minutes early to start and late to stop.
4. Choose where your church writes the sermon title: the title of the plan, or an item in the order of service such as "Sermon: The Title". The speaker is whoever is scheduled in a team position such as **Speaker**.

Good to know:

- Keep your weekly services in the **Schedule** tab. They are used when Planning Center has no matching service. Special services and dates changed by hand win over Planning Center.
- Plans are read every 15 minutes, and every 5 minutes around a service. Without internet, the last known times are used.
- Changed times are not picked up during a recording. Use **Change** in the **Schedule** tab to make a recording stop later.
- If the title was added after the service, open **More > Title and Speaker** in the **Recordings** tab and choose **Use Planning Center**.

## Church Community Builder

SermonRecord can also read the public calendar of Church Community Builder (Pushpay ChMS), to record at the times of the events you choose. It never changes anything there.

1. In Church Community Builder, an administrator opens **Settings > API** and creates an API user for SermonRecord. On its **Services** tab, tick only `public_calendar_listing`.
2. In **Settings > Integrations**, choose **Church Community Builder**, enter your church address and that API user, and choose **Connect**. They are kept in the Mac's keychain.
3. Choose the events that take place in this room, and how many minutes early to start and late to stop.
4. To fill in the sermon details, write them in the event's description, each on its own line: "Sermon: The Title", "Speaker: The Name" and "Scripture: John 3:16". You can also use the event's name as the title.

Good to know:

- Only approved public events can be read. Every event with a name you chose is used.
- Event times have no time zone, so the Mac must be set to your church's.
- Weekly services, dates changed by hand, updates and changes during a recording work as they do for Planning Center. If both have the same service, the times in Planning Center are used.

The separate Companion module below isn't needed for this. It shows events on buttons.

## Each week

- **Record** tab: type the title and speaker. Recording starts and stops by itself, or use the big button. If the sound is too quiet or too loud, click the number below the sound meters. You can also mute the recording there. A yellow warning appears if the sound stays too loud, too quiet or distorted, or is muted. Warnings lie over the bottom of the picture. Click the arrow on one to make it smaller.
- **Recordings** tab: choose **Trim**, press **Start Here** and **End Here**, and save. The full recording is always kept, and never changed.
- **Schedule** tab: skip or change a single date, or add a special service.

## Lighting and color

The **Lighting** tab looks at the live picture and says what to change on the lights and the camera. You need two people, about ten minutes, and a sheet of plain white printer paper.

1. **Get ready**: turn on the sermon lights, put someone where the speaker stands, and set the camera to manual.
2. **Face**: make both sides of the face about equally bright.
3. **Background**: keep it darker than the speaker, without glaring windows or screens.
4. **Brightness**: set the camera's iris and gain until the needle is in the green part.
5. **Color**: set the camera's white balance until white paper looks white.
6. **Compare**: see the picture before and after, and what to write down.

Good to know:

- Brightness and color are judged by the white paper and not by the face, so the advice suits every skin tone.
- SermonRecord finds the face by itself. If it can't, or finds the wrong one, drag a box around it in the picture. The same works for the paper.
- It only looks at the picture. You change the lights and the camera yourself, and the recording is never altered.
- The pictures stay on the Mac and are forgotten when you start over or quit.

## Picture in picture

In **Settings > Video**, choose **Add Another Source**, up to four in total. Pick which one supplies the sound in **Settings > Sound**. The **Record** tab then shows a small view of each source. Click one to make it the main picture, and choose **One picture**, **Picture in picture** or **Side by side**. You can change this while recording. What you see is what gets recorded, in one file.

## If something goes wrong

If a recording is interrupted, SermonRecord saves what it has and carries on in a new file. Choose **Help > Save Troubleshooting Log** to save one text file to send for support. It has no video, sound, passcode or logins for Planning Center or Church Community Builder, but it does include service names, sermon titles, speaker names, file names and source names.

## Files

| File | Contents |
| --- | --- |
| `Date - Title - Speaker (full recording).mov` | Everything that was recorded |
| `Date - Title - Speaker.mp4` | The trimmed video. The picture is copied without loss of quality. |
| `Date - Title - Speaker.m4a` | Audio only |

Video is HEVC (H.265), with stereo sound. Approximate size per hour at 30 frames per second:

| Quality | 4K | 1080p |
| --- | --- | --- |
| Maximum quality | 11 GB | 3.7 GB |
| Recommended | 7.3 GB | 2.5 GB |
| Smaller files | 4.5 GB | 1.5 GB |

## Bitfocus Companion

The disk image has a **Bitfocus Companion** folder with this module, the one for Church Community Builder, and a readme for each. See the [readme](companion-module/README.txt) on importing and using it. The control protocol is described in [docs/COMPANION.md](docs/COMPANION.md).

A separate module shows events from Church Community Builder (Pushpay ChMS) in Companion, for buttons and titles. It works without SermonRecord. It is in the same folder of the disk image. See its [readme](ccb-companion-module/README.txt) and [help](ccb-companion-module/companion/HELP.md).

## For developers

Open `Package.swift` in Xcode, or run `swift test`. `scripts/build-app.sh` builds the universal app. Set `SIGN_IDENTITY` to a Developer ID certificate to sign it; it must then also be notarized. `scripts/build-dmg.sh` packs it into a disk image and needs `pip install 'dmgbuild>=1.6.7'`.

To release, publish a GitHub release on `main`, using the version at the top of [CHANGELOG.md](CHANGELOG.md) as the tag. Leave the title and notes empty: GitHub fills them in and attaches the files. Each commit is built once, on its branch, and `main` and the release use the files of that build.

| Folder | Purpose |
| --- | --- |
| `Sources/SermonCore` | Schedule, naming, backup, warnings, remote protocol, reading Planning Center and Church Community Builder |
| `Sources/CaptureBridge` | Blackmagic and NDI input |
| `Sources/SermonMedia` | Recording, trimming, Companion server |
| `Sources/SermonRecord` | The app's screens |
| `companion-module` | The Companion module |
| `ccb-companion-module` | The Companion module for Church Community Builder |
| `Tests` | Tests, with a photo to find a face in |
| `brand` | Logo, app icon, colors and how to use them |
| `installer` | The disk image's readme, helper and layout |
