SERMONRECORD MODULE FOR BITFOCUS COMPANION

This lets Companion buttons (Stream Deck and others) control SermonRecord and
show what it is doing. You need Companion 4.0 or later.

The module is the file named SermonRecord-Companion-Module-(version).tgz.
Don't unzip or double-click it. Companion opens it for you.


1. TURN ON CONTROL IN SERMONRECORD

   - On the Mac that records, open SermonRecord.
   - Choose SermonRecord > Settings > Companion.
   - Turn on "Allow control from Bitfocus Companion".
   - Type a passcode and click Apply. This is recommended: without one, anyone
     on your network can start and stop recordings.
   - Note the address and port shown there. The port is normally 8771.


2. IMPORT THE MODULE INTO COMPANION

   - On the computer that runs Companion, open Companion's web page.
   - Open the Modules page.
   - Click "Import module package".
   - Choose the SermonRecord-Companion-Module .tgz file.

   If importing isn't allowed, you are probably using Companion's page from a
   different computer. Do this step on the computer that runs Companion, or
   turn on "Restricted modules" in the Companion launcher's settings, under
   Dangerous Features.


3. ADD THE CONNECTION

   - Open the Connections page and add a connection.
   - Search for "SermonRecord" and add it.
   - Enter the Mac's address, the port and the passcode.
     If Companion runs on the same Mac, use the address 127.0.0.1
   - Save. The status should change to OK.


4. ADD BUTTONS

   Open the Buttons page, then the Presets tab, and choose SermonRecord.
   Drag any of these onto a button:

   Start or stop        Shows the status and time recorded. Red while recording.
   Start / Stop         Separate buttons, if you prefer them.
   Start / Stop,        The same, with a picture in place of the words.
   with picture         Start turns red while recording.
   Time left            Counts down to the scheduled stop.
   Logo and status      The SermonRecord logo, with Ready, Recording, No video or
                        Offline below it. It only shows; pressing does nothing.
   Warnings             Shows problems such as no video or no sound.
   Next service         Shows the next scheduled recording.
   Skip or restore next Skips the next weekly service, or brings it back.

   Louder / Quieter     Changes the level of the recorded sound by 1 dB, and
                        shows the level.
   Mute or unmute       Red while the recorded sound is muted. The sound comes
                        back by itself when the next recording starts.
   Sound meter          Shows how loud the recorded sound is.

   One picture, Picture in picture, Side by side
                        Choose the layout. Green shows which one is on.
   Main 1 to 4          Choose the main picture. Red shows which one is on,
                        gray means that source has no video.
   Swap pictures        Trades the main and small pictures.

   The sound buttons need SermonRecord 1.6 or later.
   The picture buttons need two or more sources in SermonRecord's settings.
   The Stop buttons act at once, without asking. Stopping a scheduled recording
   ends it for that service. It won't start again by itself.


MAKING YOUR OWN BUTTONS

   Actions     Start recording; Stop recording; Start or stop recording;
               Skip, restore, or skip/restore the next scheduled service;
               Set title, speaker or scripture

               Set layout; Set main picture; Set second picture; Swap;
               Set small picture position; Set small picture size

               Make the sound louder or quieter; Set the sound level;
               Mute, unmute, or mute/unmute the sound

   Feedbacks   Layout is; Source is the main picture; Source is the second
               picture; Source has no video;
               Recording; Recording is about to stop; Any warning;
               Critical warning; No video signal; No sound;
               Sound is muted;
               Next service is skipped; SermonRecord is not connected

   Variables   status, elapsed, remaining, service, next_name, next_time,
               next_skipped, alert, video_format, audio_level, free_hours,
               layout, main_source, inset_source, title, speaker, scripture,
               sound_level, sound_muted

   To show a variable on a button, type it like this, using your connection's
   name in Companion:  $(sermonrecord:elapsed)


IF IT DOESN'T CONNECT

   Connection failure   Check that SermonRecord is open, that control is turned
                        on, and that the address and port match. Both computers
                        must be on the same network. If the Mac's firewall is
                        on, allow SermonRecord in System Settings > Network >
                        Firewall.
   Wrong passcode       Enter the same passcode in SermonRecord and Companion.
   Address changed      Ask whoever runs your network to give the Mac a fixed
                        address.
