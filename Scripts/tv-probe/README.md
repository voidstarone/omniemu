# TV probe

Measures how long the LG TV takes to show a video frame, before any streaming is built.

The left square is in the video, the right square is drawn on the interface layer. Both turn white
at the moment the frame is handed to the decoder. Film the screen at 240 fps and count the frames
between them.

Remote: OK lights the bar below the right square at once, which shows the interface layer's own
delay when the button press is filmed too; left and right change the test (the dots show its number), up turns
timestamps on and off (blue mark), Back quits. A red bar means an error; see `/tmp/tvprobe.log`.
Each run writes `/tmp/tvprobe-*.csv` with the decoder's queue length for every frame.

Tests: 1 H.264 1080p60, 2 HEVC 1080p60, 3 H.264 1440p120, 4 HEVC 1440p120.

Build: `./build.sh <folder of github.com/webosbrew/tv-native-apis>`
