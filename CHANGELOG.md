# Release notes

Newest first. Each heading is a version and its title. The release build copies them to GitHub.

## v1.10.0: Updates in Settings, and one download with everything in it

**New**
- **Settings > Updates** tells you whether there is a newer SermonRecord. One button downloads it, and the page lists the steps to install it.
- The download, SermonRecord.dmg, now has everything in it: the app, a **Read Me First** file about installing, updating and setting up, and a **Bitfocus Companion** folder with both Companion modules and their readmes. The Church Community Builder module used to be a separate download. Every new version will come this way.

**Fixed**
- The installer window shows its arrow and step labels again. They were missing in v1.9.0, and probably in earlier versions, on Macs with macOS 15.

**Good to know**
- SermonRecord doesn't update itself. You choose when, so that nothing changes just before a service.
- It looks for updates only when you open that page. It asks GitHub for the list of versions, and sends nothing about you or your church.
- To get this version, download it from GitHub one more time. After that, you can use Settings > Updates.
- If Companion runs on a Windows computer, which can't open the disk image, download the modules separately from the same page as before.
- After a version is published, its files should now appear on the download page within minutes instead of up to an hour or more.
- Finding a newer version has been tested with made-up versions. The first real update from this page will be the one after this.

## v1.9.0: A new steeple logo, and new colors to match

**New**
- SermonRecord has a new logo and app icon: a gold church steeple with a record dot, on maroon. Look for the maroon icon in the Dock and in Applications.
- The app has new colors and lettering to match: a brighter maroon, warm gold, and headings in the letters of the logo. Dark mode has new colors too.
- Companion: two buttons with pictures, one to start recording and one to stop. They are under Presets > Recording. Import the new SermonRecord module (1.4.0) to get them, and the new logo on the status button.

**Good to know**
- Everything is where it was and works the same way. Red still means recording, and yellow still means a warning.
- The start button in Companion turns red while recording, and both turn grey when SermonRecord isn't connected.
- Your recordings, settings and schedule stay as they were, and your buttons in Companion keep working without the new module. Buttons you already made keep the old logo until you add them again.
- After you update, the Mac may show the old icon for a while. Restarting the Mac usually helps.
- The new look has been checked in test pictures, but not yet during a service. The new buttons have not yet been tested in Companion or on a real Stream Deck.

## v1.8.0: A step-by-step guide to better lighting and color

**New**
- A **Lighting** tab that helps you get a good picture. It looks at your live video and tells you what to change, one step at a time: the light on the face, the background, the camera's brightness, and its color. A needle moves as you turn a dimmer or change the camera, and you stop when it is in the green part.
- You need two people, about ten minutes, and a sheet of white printer paper. The person at the pulpit holds up the paper, and SermonRecord uses it to judge brightness and color. That way the advice is right for every skin tone.
- At the end you see the picture before and after, and what to write down so that it stays this way.

**Good to know**
- SermonRecord doesn't change your lights, your camera or your recordings. It only tells you what to change.
- It finds the face by itself. If it can't, or picks the wrong one, drag a box around the face in the picture.
- The names of settings differ between cameras. Look for iris or exposure, gain or ISO, and white balance.
- With several video sources, choose the camera at the top of the tab.
- You can use it during a recording, but your changes can then be seen in the recording. It is better to do this before a service.
- The pictures stay on your Mac, and are forgotten when you start over or quit.
- This has been tested with a photo and made-up pictures, but not yet with a real camera, stage lights or a person in a church. If the advice looks wrong to you, trust your eyes.

## v1.7.0: A new logo, and a new look to match

**New**
- The whole app now looks like its new logo: a burgundy bar at the top with the logo and the tabs, warm cream pages, and the logo's lettering in the headings. If your Mac uses dark mode, the pages are dark burgundy instead.
- SermonRecord has a new logo and app icon: an open Bible with a cross and sound bars, in a round cream badge on burgundy. Look for the burgundy icon in the Dock and in Applications.
- Companion: a button with the logo that shows Ready, Recording, No video or Offline. Import the new SermonRecord module (1.3.0) to get it. It is under Presets > Status.

**Good to know**
- Everything is where it was and works the same way. The Record, Recordings and Schedule tabs are now at the top right of the window.
- The Record button is now burgundy with a red dot, and Stop is light with a dark edge. The red REC label, the colors of the sound meters and the warnings are as they were.
- The installer window has the new colors too.
- Your recordings, settings and schedule stay as they were, and your buttons in Companion keep working without the new module.
- After you update, the Mac may show the old icon for a while. Restarting the Mac usually helps.
- The new look has been checked in test pictures, but not yet by anyone using it during a service.
- The logo button has not yet been tested in Companion or on a real Stream Deck.

## v1.6.1: The picture keeps its size

**Improved**
- Warnings now lie over the bottom of the picture on the Record tab, instead of pushing it smaller. Click the arrow on a warning to fold it down to a small label, and click the label to read it again. The warnings are only on screen and never in the recording.

**Fixed**
- The picture no longer changes size when you change the sound level, mute the sound or choose another layout, or when the sermon details are filled in for you.

## v1.6.0: Sound controls, headphones, and an Integrations tab

**New**
- Make the recorded sound louder or quieter, by up to 24 dB, or mute it. Click the number below the sound meters on the Record tab, or use Settings > Sound. You can change it during a recording. The level is remembered for each sound source.
- A yellow warning appears if the sound stays too loud, arrives distorted, or is very quiet for a few minutes. Until now there was only a warning for no sound at all.
- Listen on headphones to exactly what is recorded, a moment later. Choose them in Settings > Sound or below the sound meters.
- Trimmed videos and audio files are brought to the same volume, the one that podcast and video services use. You can turn this off in Settings > Files. The full recording is never changed.
- Reduce low rumble, such as air conditioning and bumped microphones. It is off until you turn it on in Settings > Sound.
- With a Blackmagic device, choose which channels of the SDI signal to record, up to 16 if the device has them.
- Companion: buttons for louder, quieter and mute, and a sound meter. Import the new SermonRecord module (1.2.0) to get them.

**Improved**
- Planning Center and Church Community Builder now share one tab in Settings, called Integrations. Choose your service at the top. A tick shows which one is connected, and you can use both. Your connections and choices stay as they were.
- The meters show the level that is recorded. When you make the sound louder, sudden loud moments are held back so that they don't distort.

**Good to know**
- A muted recording shows a warning, and the sound comes back by itself when the next recording starts.
- The controls change only the recording, not the sound in the room. If the sound is already distorted when it reaches the Mac, turn it down at the sound board instead.
- Use headphones, not loudspeakers, to listen. Loudspeakers near a microphone can make it howl.
- Not yet tested with a real sound board, audio interface, headphones, Blackmagic device or Stream Deck. Make a short trial recording and listen to it.

## v1.5.0: Church Community Builder in the app

**New**
- Connect SermonRecord to Church Community Builder (Pushpay ChMS) in its own tab in Settings, and choose which events in your church calendar to record. Recording starts a few minutes early and stops a few minutes late. SermonRecord only reads the calendar and never changes it.
- The title, speaker and scripture are filled in from lines in the event's description, such as "Sermon: The Title" and "Speaker: The Name". You can also use the event's name as the title. Anything you type yourself is kept.
- Your weekly services are still used when there is no matching event, and changes you make by hand always win. If Planning Center has the same service, its times are used and it is recorded once.
- A warning appears if the calendar can't be read for a while. The last known times are still recorded.

**Improved**
- Check Now in the Planning Center tab also looks for new service types.

**Good to know**
- Not yet tested with a real church account. Check the Schedule tab and make a trial recording before you rely on it for a service.
- An administrator needs to create an API user in Church Community Builder. It is separate from your own login, and is kept in the Mac's keychain. After you update the app, macOS may ask for permission to use it. Choose Always Allow.
- Only approved public events can be read, and everyone who can see the calendar can read the description.
- Set the Mac to your church's time zone, because the calendar doesn't say which one it uses.
- The troubleshooting log now also includes the events you chose and their details. It never includes your church address or the API user.
- The Church Community Builder module for Companion is separate and hasn't changed. You don't need it for this.

## v1.4.0: Planning Center, and Church Community Builder for Companion

**New: Planning Center**
- Connect to Planning Center Services in the new Planning Center tab in Settings. SermonRecord only reads your plans and never changes them.
- Record at the service times in your plans, starting a few minutes early and stopping a few minutes late. Your weekly services are still used when there is no matching plan, and changes you make by hand always win.
- The sermon title, speaker and scripture are filled in from the plan. Anything you type yourself is kept.
- Title added after the service? In Recordings, choose More > Title and Speaker, then Use Planning Center.
- A warning appears if Planning Center can't be read for a while. The last known times are still recorded.

**New: Church Community Builder**
- A separate Bitfocus Companion module for Church Community Builder (Pushpay ChMS), attached below. It shows the current and next events, countdowns and attendance on buttons, and you can use them in titles. It can also look up other values, such as an answer from a form.
- It only reads from Church Community Builder, and it works without SermonRecord.

**Good to know**
- Neither one has been tested with a real church account yet, and the Church Community Builder module hasn't been tested inside Companion. Check the Schedule tab before you rely on Planning Center for a service.
- Planning Center needs a Personal Access Token. It gives the same access as signing in, so create it with an account that can only view plans. It is kept in the Mac's keychain.
- After you update the app, macOS may ask for permission to use the token. Choose Always Allow. Until then, the last known times are used.
- A planned service takes the place of a weekly one when their times mostly overlap. Otherwise both are recorded.
- When one service closely follows another, the extra minutes are shortened so that they don't overlap.
- Changes to the times in Planning Center are not picked up while a recording is running. To make it stop later, choose Change in the Schedule tab.
- The troubleshooting log now also includes the services, sermon titles and speakers from your plans. It never includes the token.
- Church Community Builder needs an API user, which an administrator creates. The attached readme explains how. Only approved public events appear.

## v1.3.0: Choose your sound device

**New**
- Record sound from any sound device on the Mac, such as Dante Virtual Soundcard or an audio interface, or keep using the sound that comes with the video over SDI or NDI. Choose it in the new Sound tab in Settings.
- Pick any two of the device's channels, or the same one twice for a mono feed.
- Move the sound earlier or later to match the picture.
- If the sound device stops, the app warns you, keeps recording, and reconnects by itself.

**Good to know**
- macOS asks for permission to use the microphone the first time you choose a sound device. It may ask again after you update the app, so open the app after an update and check the sound before a service.
- Sound in an SDI signal is taken from channels 1 and 2.
- Not yet tested with a real Dante network, audio interface or Blackmagic device.

## v1.2.2: Release notes on every version

This only set up release notes like these. The app is the same as v1.2.1.

## v1.2.1: Picture in picture and a troubleshooting log

**New**
- Record from up to four video sources. Show one picture, picture in picture or side by side, and change it while recording.
- Choose which source supplies the sound.
- Save a troubleshooting log from the Help menu. It has no video, sound or passcode, but it does include sermon titles, speaker names, file names and source names.
- Control the layout and sources from Bitfocus Companion. This needs version 1.1.0 of the Companion module, attached below.

**Improved**
- If a recording is interrupted, the app saves what it has and carries on in a new file by itself.
- Error messages include the full error code.

**Good to know**
- The cause of the "recording was interrupted" message isn't known yet. If you see it, save the troubleshooting log and send it in.
- Not yet tested with Blackmagic devices, on a real Intel Mac or inside Companion.

## v1.2.0: Replaced by v1.2.1

This was published before the new features were added, so the app is the same as v1.1.3. Use v1.2.1 instead.

## v1.1.3: Easier installation

**New**
- A disk image installer, with a helper that lets macOS open the app.
- A readme on importing and using the Companion module, and a clearer file name for the module.

**Improved**
- The app's version number now matches the release.

## v1.1.1: First release

**New**
- Record one video source from Blackmagic or NDI, in up to 4K, with small file sizes.
- Weekly schedule with automatic start and stop. Skip or change a single date, or add a special service.
- Trim the beginning and end, and save the audio on its own.
- Warnings about missing video, silence and low disk space.
- Sermon title and speaker in the file names, automatic backup copies, and reminders to clean up old recordings.
- Control and feedback with Bitfocus Companion.
