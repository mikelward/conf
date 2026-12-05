# kitty runs main() on each desktop notification a program in it sends
# (OSC 9, 99 or 777, such as Claude Code's), and on its own when a long
# command finishes, before it shows the notification (kitty 0.36.0+).
#
# A desktop notification names only the app, kitty, never the window, so
# tide could only mark every kitty window for attention. A bell names its
# window: kitty asks the compositor to activate that one, which tide marks
# on its own (tide SPEC.md §14.4), and on a Mac macos.conf's tide-bell
# tells tide for macOS which window rang. So each notification rings the
# bell in the window that sent it, and is still shown as usual.

from kitty.fast_data_types import get_boss
from kitty.utils import log_error


def main(nc) -> bool:
    # 0 is kitty's own, such as its update notice, from no window.
    window_id = nc.channel_id
    if not window_id:
        return False
    try:
        window = get_boss().window_id_map.get(window_id)
        if window is None:
            log_error(f'notifications.py: window {window_id} is gone; no bell for its notification')
        else:
            window.screen.bell()
    except Exception as e:
        # The notification still shows; only its window's mark is lost.
        log_error(f'notifications.py: could not ring the bell in window {window_id}: {e!r}')
    # Never filter the notification out.
    return False
