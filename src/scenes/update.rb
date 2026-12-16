# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

class Scene_Update_Confirmation
  def initialize(toscene=nil, version_string=nil, at_startup: false)
    @toscene = toscene || Scene_Loading.new
    @version_string = version_string
    @at_startup = at_startup
  end

  def main
    version=@version_string.to_s
    version=$update_version_string.to_s if version==""
    msg = if version!=""
      p_("Update", "A new version of Elten is available: %{version}. Do you want to download and install it?")%{:version=>version}
    else
      p_("Update", "A new version of this program is available. Do you want to download and install it?")
    end
    install = @at_startup ? confirm_startup_update(msg) : confirm(msg)
    if install
      $scene = Scene_Update.new
    else
      $denyupdate = true
      $scene = $preinitialized == true ? Scene_Main.new : @toscene
    end
  end

  private

  def confirm_startup_update(message)
    options = [_("No"), _("Yes"), p_("Update", "Do not check for updates at startup")]
    choice = selector(options, header: message, cancel_index: 0, flags: ListBox::Flags::AnyDir)
    disable_startup_update_checks if choice == 2
    choice == 1
  end

  def disable_startup_update_checks
    writeconfig("Updates", "CheckAtStartup", false)
    Configuration.checkupdates = false
  rescue SystemCallError, IOError => error
    Log.error("Cannot save startup update preference: #{error.class}: #{error.message}")
    alert(p_("Update", "Could not save the startup update preference. The update is postponed until the next launch."))
  end
end

class Scene_Update
  def main
        $updating = true
        if $downloadstarted != true
        $started = true
    loop_update
  end
  speak(p_("Update", "Please wait while files are downloaded."))
            unless download_verified_installer(use_waiting: true, can_cancel: false)
              alert(p_("Update", "The update could not be downloaded or verified."))
              $updating = false
              $downloadstarted = false
              $scene = Scene_Main.new
              return
            end
    speech_wait
    if Session.logged?
    alert(p_("Update", "The update has been downloaded. To install it, the program must be restarted. Press Return to continue or Esc to cancel."))
    cn=true
    deadline = Time.now.to_f + 30
    while Time.now.to_f < deadline
      loop_update
      break if key_pressed?(:key_enter)
      if key_pressed?(:key_escape)
        cn=false
        $scene=Scene_Main.new
                break
        end
      end
    else
      cn=true
      alert(p_("Update", "The update will now be installed. The program will restart."))
      end
      if cn == true                      
      $exit=true  
                                        $scene=nil
    $exitupdate=true
    end
    end
      end
  
  class Scene_ReInstall
  def main
        $updating = true
        speak(p_("Update", "Please wait while files are downloaded."))
                $downloadstarted = true
        speak(p_("Update", "Please wait while files are downloaded."))
            unless download_verified_installer(use_waiting: true, can_cancel: false)
              alert(p_("Update", "The update could not be downloaded or verified."))
              $updating = false
              $downloadstarted = false
              $scene = Scene_Main.new
              return
            end
    speech_wait
    alert(p_("Update", "The program will now be reverted to the latest stable version. Elten will restart. This may take several minutes."))
      $exit=true  
                                        $scene=nil
    $exitupdate=true
    end
  end
