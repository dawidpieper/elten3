# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

module EltenAPI
  module Common
    private

    # @return [String] returns ALT if menu was closed using an alt menu
    def usermenu(user, submenu = false, left = false, close_parent: nil)
      user_info = userinfo(user, true)
      return if user_info == -1

      if user_info.archived
        alert(p_("EAPI_Common", "This account is archived"))
        return
      end

      ringtone = user_ringtone_set?(user)
      blacklisted = nil
      if Session.logged? && !user.to_s.casecmp?(Session.name.to_s)
        begin
          blacklisted = EltenLink::Accounts.blacklist(elten_link).any? { |name| name.casecmp?(user.to_s) }
        rescue EltenLink::Error => error
          Log.warning("Could not load blacklist actions: #{error.message}")
        end
      end
      actions = user_menu_actions(user, user_info, ringtone, blacklisted: blacklisted)
      play_sound("menu_open") unless submenu
      Menu.menubg_play if !submenu && Configuration.bgsounds == true && Configuration.soundthemeactivation == true

      labels = actions.map { |action| action[:label] }
      menu = if submenu
        ListBox.new(labels, header: "")
      else
        ListBox.new(labels, header: "", index: 0, flags: ListBox::Flags::AnyDir)
      end
      menu.focus

      loop do
        loop_update
        if key_pressed?(:key_enter)
          action = actions[menu.index]
          if action
            play_sound("menu_close")
            Menu.menubg_close
            close_parent.call if action[:close_all] && close_parent.respond_to?(:call)
            action[:handler].call
            if action[:close_all]
              loop_update
              return "ALT"
            end
            break
          end
        end

        if key_pressed?(:key_alt)
          return "ALT" if submenu
          break
        end

        if key_pressed?(:key_escape)
          loop_update
          return if submenu
          break
        end

        if submenu && ((key_pressed?(:key_up) && !left && menu.index == 0) || (key_pressed?(:key_left) && left))
          loop_update
          return
        end
        menu.update
      end

      Menu.menubg_close unless submenu
      play_sound("menu_close") unless submenu
    end

    def user_menu_actions(user, user_info, ringtone, blacklisted: nil)
      guest = !Session.logged?
      in_contacts = user_info.in_contacts unless guest
      banned = user_info.banned
      has_blog = user_info.has_blog
      has_honors = user_info.honors > 0
      callable = user_info.callable
      feed_followed = user_info.feed_followed
      monitored = user_info.monitored
      actions = []

      unless guest
        actions << user_menu_action(p_("EAPI_Common", "Write a private message")) do
          insert_scene(Scene_Messages_New.new(user, "", "", Scene_Main.new), true)
        end
      end

      actions << user_menu_action(p_("EAPI_Common", "Visiting card")) do
        visitingcard(user)
      end

      if has_blog
        actions << user_menu_action(p_("EAPI_Common", "Show user blogs")) do
          insert_scene(Scene_Blog_List.new(user, Scene_Main.new), true)
        end
      end

      actions << user_menu_action(p_("EAPI_Common", "Show feed")) do
        insert_scene(Scene_FeedViewer.new(user), true)
      end

      unless guest
        follow_label = if feed_followed
          p_("EAPI_Common", "Unfollow feed")
        else
          p_("EAPI_Common", "Follow feed")
        end
        actions << user_menu_action(follow_label) do
          if set_feed_follow(user, follow: !feed_followed)
            if feed_followed
              alert(p_("EAPI_Common", "You are no longer following this feed"))
            else
              alert(p_("EAPI_Common", "Feed followed"))
            end
          end
        end
      end

      if !guest && callable
        actions << user_menu_action(p_("EAPI_Common", "Call this user"), close_all: false) do
          voicecall(nil, nil, [user])
        end
      end

      unless guest
        ringtone_label = if ringtone
          p_("EAPI_Common", "Unset ringtone")
        else
          p_("EAPI_Common", "Set ringtone")
        end
        actions << user_menu_action(ringtone_label) do
          if ringtone
            set_ringtone(user, nil)
            alert(p_("EAPI_Common", "Ringtone removed"))
          elsif requires_premiumpackage("audiophile")
            file = get_file(
              p_("EAPI_Common", "Select ringtone for user %{user}") % { user: user },
              path: EltenPath.with_separator(Dirs.documents),
              save: false,
              extensions: [".mp3", ".wav", ".ogg", ".mod", ".m4a", ".flac", ".wma", ".opus", ".aac", ".aiff", ".w64"]
            )
            if file
              set_ringtone(user, file)
              alert(p_("EAPI_Common", "Ringtone changed"))
            end
          end
        end
      end

      actions << user_menu_action(p_("EAPI_Common", "Show forum posts")) do
        insert_scene(Scene_Forum_UserPosts.new(user, Scene_Main.new), true)
      end

      if has_honors
        actions << user_menu_action(p_("EAPI_Common", "badges of this user")) do
          insert_scene(Scene_Honors.new(user, Scene_Main.new), true)
        end
      end

      unless guest
        monitor_label = if monitored
          p_("EAPI_Common", "Do not monitor this user")
        else
          p_("EAPI_Common", "Notify me when this user comes online")
        end
        actions << user_menu_action(monitor_label) do
          if monitored
            if delete_online_monitor(user)
              alert(p_("EAPI_Common", "This user is no longer monitored"))
            end
          else
            options = [
              p_("EAPI_Common", "Notify me once when this user comes online"),
              p_("EAPI_Common", "Notify me whenever this user comes online")
            ]
            selection = selector(options, header: p_("EAPI_Common", "Online monitor"), start_index: 0, cancel_index: -1)
            if selection >= 0 && add_online_monitor(user, permanent: selection)
              alert(p_("EAPI_Common", "This user is now monitored"))
            end
          end
        end

        contacts_label = if in_contacts
          p_("EAPI_Common", "Remove from contact list")
        else
          p_("EAPI_Common", "Add to contact list")
        end
        actions << user_menu_action(contacts_label) do
          if in_contacts
            confirm(p_("EAPI_Common", "Are you sure you want to delete this contact?")) do
              if $scene.is_a?(Scene_Contacts)
                $scene.delete_contact(user)
              else
                insert_scene(Scene_Contacts_Delete.new(user, Scene_Main.new), true)
              end
            end
          else
            insert_scene(Scene_Contacts_Insert.new(user, Scene_Main.new), true)
          end
        end

        unless blacklisted == nil
          blacklist_label = blacklisted ? p_("EAPI_Common", "Remove from blacklist") : p_("EAPI_Common", "Add to blacklist")
          actions << user_menu_action(blacklist_label, close_all: false) do
            change_user_blacklist(user, blacklisted: !blacklisted)
          end
        end
      end

      if Session.moderator > 0
        moderation_label = banned ? p_("EAPI_Common", "Unban globally") : p_("EAPI_Common", "Ban globally")
        actions << user_menu_action(moderation_label) do
          scene = banned ? Scene_Ban_Unban.new(user, Scene_Main.new) : Scene_Ban_Ban.new(user, Scene_Main.new)
          insert_scene(scene, true)
        end
      end

      if $usermenuextra.is_a?(Hash) && !guest
        $usermenuextra.each do |label, definition|
          actions << user_menu_action(label) do
            program_class, *arguments = definition
            scene = program_class.new
            scene.userevent(user, *arguments)
            insert_scene(scene, true)
          end
        end
      end

      actions
    end

    def change_user_blacklist(user, blacklisted:)
      question = if blacklisted
        p_("Account", "The users added to your black list cannot send you private messages. Are you sure  you want to continue?")
      else
        p_("Account", "Are you sure you want to remove this user from the black list?")
      end
      return false unless confirm(question)

      if blacklisted
        EltenLink::Accounts.add_to_blacklist(elten_link, user)
        alert(p_("Account", "User %{user} has been added to your blacklist") % { user: user })
      else
        EltenLink::Accounts.delete_from_blacklist(elten_link, user)
        play_sound("editbox_delete")
        alert(p_("Account", "The user has been removed from the blacklist."))
      end
      true
    rescue EltenLink::Error => error
      case error.code.to_s
      when "accounts.blacklist_moderator"
        alert(p_("Account", "You cannot add an administrator to the black list."))
      when "accounts.blacklist_exists"
        alert(p_("Account", "This user is already on your black list."))
      when "users.not_found"
        alert(p_("Account", "The user cannot be found."))
      else
        alert(error.message)
      end
      false
    end

    def user_menu_action(label, close_all: true, &handler)
      { label: label, close_all: close_all, handler: handler }
    end

    def user_ringtone_set?(user)
      ringtone_file = EltenPath.join(Dirs.eltendata, "ringtones.json")
      return false unless FileTest.exists?(ringtone_file)

      ringtones = JSON.load(File.binread(ringtone_file))
      ringtones[user].is_a?(String) && FileTest.exists?(ringtones[user])
    end
  end
end
