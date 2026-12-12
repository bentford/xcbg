# brief

## Overview

Xcbg will be a frontend native mac app for xcb. See ~/Devel/xcb/ for this tool.

I want this app to be a single window that has a run button. You can load workspaces into the window, so we need a way to represent each workspace. Each workspace would have a log window to show output from the built simulator/device app. We should be able to switch workspaces with keyboard shortcuts: CMD+1, CMD+2, or CTRL+1, CTRL+2. or CMD+SHIFT+] to go right and CMD+SHIFT+[ to go left.

CMD+R should run the workspace.

We need a way to select the simulator and have a similar search in the selection menu.

Build output should show in the log window. Test output should also show in the window. After the build goes, log output would show there.

This mac app should install xcb as a dependency. It should call xcb and and pipe it's output back. For simulator selection this tool can do that itself if needed. Also, maybe we can consume xcb as a library instead of calling it, this might be better
