import sys

if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "toggle-account":
        from core.cli import handle_toggle_account_cli

        handle_toggle_account_cli(sys.argv)
    elif len(sys.argv) > 1 and sys.argv[1] == "create-event":
        from core.cli import handle_create_event_cli

        handle_create_event_cli(sys.argv)
    elif len(sys.argv) > 1 and sys.argv[1] == "edit-event":
        from core.cli import handle_edit_event_cli

        handle_edit_event_cli(sys.argv)
    elif len(sys.argv) > 1 and sys.argv[1] == "nextcloud-account":
        from core.cli import handle_nextcloud_account_cli

        handle_nextcloud_account_cli(sys.argv)
    elif "--background" in sys.argv:
        from core.daemon import background_sync

        background_sync()
    else:
        from core.cli import interactive_wizard

        interactive_wizard()
