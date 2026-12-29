# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

module BlogTreeNavigation
  def enter_from_blog_tree
    @from_blog_tree = true
    self
  end

  private

  def focus_blog_list
    announce_header = !@from_blog_tree
    @from_blog_tree = false
    @sel.focus(announce_header: announce_header)
  end

  def return_to_blog_parent(scene)
    scene.enter_from_blog_tree if scene.is_a?(BlogTreeNavigation)
    $scene = scene
  end
end

class Scene_Blog
  include BlogTreeNavigation

  def initialize(index=0)
    index=0 if index==6
    @index=index
  end

  def main
    @sel = ListBox.new([p_("Blog", "Managed blogs"),p_("Blog", "Recently updated blogs"),p_("Blog", "Frequently updated blogs"),p_("Blog", "Frequently commented blogs"),p_("Blog", "Followed blogs"), p_("Blog", "Blogs popular with my friends"), p_("Blog", "Open an external WordPress blog"), p_("Blog", "Followed blog posts"), p_("Blog", "Received mentions"), p_("Blog", "Blogs library")],header: p_("Blog", "Blogs"),index: @index)
    unless Session.logged?
      [0, 4, 5, 7, 8, 9].each { |index| @sel.disable_item(index) }
    end
    focus_blog_list
    loop do
      loop_update
      @sel.update
      update
      break if $scene != self
    end
  end

  def update
    if key_pressed?(:key_escape)
      $scene = Scene_Main.new
      return
    end
    if key_pressed?(:key_enter) or key_pressed?(:key_right)
      @index = @sel.index
      case @index
      when 0..5
        type = @index.zero? ? Session.name : @index - 1
        $scene = Scene_Blog_List.new(type, self, list_name: @sel.options[@index]).enter_from_blog_tree
      when 6
        address = input_text(p_("Blog", "Type blog address"), flags: 0, text: "", escapable: true)
        if address
          address.gsub!(/http(s?)\:\/\//, "")
          address.delete!("/")
          $scene = Scene_Blog_List.new(5, self, "[*#{address}]")
        else
          @sel.focus
        end
      when 7, 8
        if requires_premiumpackage("courier")
          filter = @index == 7 ? "FOLLOWED" : "MENTIONED"
          $scene = Scene_Blog_Posts.new(Session.name, filter, parent: self).enter_from_blog_tree
        end
      when 9
        $scene = Scene_Blog_List.new(8, self, :library).enter_from_blog_tree
      end
    end
  end
end

class Scene_Blog_Main
  include BlogTreeNavigation

  def initialize(owner=Session.name,categoryselindex=0,scene=nil,check=false)
    @owner=owner
    @categoryselindex = categoryselindex
    @postselindex = 0
    @check=check
    @scene=scene
  end

  def main
    @isowner = (blogowners(@owner) || []).include?(Session.name)
    if @check==true    
begin
exist = EltenLink::Blog.exists?(elten_link, blog: @owner)
rescue EltenLink::Error
  alert(_("Error"))
  $scene = Scene_Main.new
  return
end
if !exist
    if @owner==Session.name
    $scene = Scene_Blog_Create.new
  else
    alert(p_("Blog", "The blog cannot be found."))
    $scene = @scene || Scene_Main.new
    end
  return
end
end
begin
blogtemp = EltenLink::Blog.categories(elten_link, blog: @owner)
rescue EltenLink::Error
  alert(_("Error"))
  $scene = Scene_Main.new
  return
end
@blogname=blogname=blogtemp.name
index = @sel ? @sel.index : @categoryselindex
selected_category = @categories[index-1] if @categories && index.positive?
@categories = []
for c in blogtemp.categories
  @categories.push(c)  if @isowner or c.posts>0
end
sel = [[p_("Blog", "All posts"), nil]] + @categories.map{|c|[c.name, c.posts.to_s]}
if selected_category
  restored = @categories.index { |category| category.id == selected_category.id }
  index = restored + 1 if restored
end
@sel = TableBox.new([nil, p_("Blog", "Posts")], sel, index: index.clamp(0, sel.size - 1), header: blogname, quiet: true)
@sel.bind_context{|menu|context(menu)}
focus_blog_list
loop do
  loop_update
  @sel.update
  update
  break if $scene != self
  end
end
def update
  if key_pressed?(:key_escape) or (key_pressed?(:key_left) and !key_held?(0x10))
    return return_to_blog_parent(@scene || Scene_Main.new)
  end
  if key_pressed?(:key_enter) or (key_pressed?(:key_right) and !key_held?(0x10))
    bopen
  end
end

def bopen
  category = @sel.index.zero? ? 0 : @categories[@sel.index - 1].id
  $scene = Scene_Blog_Posts.new(@owner, category, @sel.index, parent: self).enter_from_blog_tree
end
  def categorynew
                          name = ""
      name = input_text(p_("Blog", "Category name"),flags: 0,text: "",escapable: true)         while name == ""
    if name != nil
begin
            category_id = EltenLink::Blog.create_category(elten_link, blog: @owner, name: name)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
else
  alert(p_("Blog", "The category has been created."))
  @sel.rows.push([name,"0"])
  @sel.reload
  c=Struct_Blog_Category.new
  c.name=name
  c.id=category_id.to_i
    @categories.push(c)
end
speech_wait
end
@sel.focus
end
def categoryrename
                          name = ""
      name = input_text(p_("Blog", "Category name"), flags: 0, text: @categories[@sel.index-1].name, escapable: true)         while name == ""
    if name != nil
begin
      EltenLink::Blog.rename_category(elten_link, blog: @owner, category_id: @categories[@sel.index-1].id, name: name)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
else
  alert(p_("Blog", "The category has been renamed."))
  @sel.rows[@sel.index][0]=name
  @sel.reload
  @categories[@sel.index-1].name=name
end
speech_wait
end
@sel.focus
end
def categorydelete
          confirm(p_("Blog", "Are you sure you want to delete category %{category}?")%{ :category => @categories[@sel.index-1].name}) {
            begin
              EltenLink::Blog.delete_category(elten_link, blog: @owner, category_id: @categories[@sel.index-1].id)
            rescue EltenLink::Error => error
        alert(error.wordpress_reason || error.code || _("Error"))
else
      alert(p_("Blog", "Category deleted"))
      @categories.delete_at(@sel.index-1)
      @sel.rows.delete_at(@sel.index)
      @sel.reload
          @sel.focus
      end
    }
  end
def context(menu)
    menu.option(p_("Blog", "Select")) {
    bopen
    }
    if @isowner and @sel.index>0
    menu.option(p_("Blog", "Rename"), nil, "e") {
          categoryrename
    }
    menu.option(_("Delete"), nil, :del) {
    categorydelete
    }
  end
  if @sel.index>0
  menu.option(p_("Blog", "Copy category URL"), nil, "c") {
  Clipboard.text=@categories[@sel.index-1].url
  alert(p_("Blog", "Category URL copied to clipboard"))
  }
  end
  if @isowner
    menu.option(p_("Blog", "New category"), nil, "n") {
    categorynew
    }
    end
            end
          end

class Scene_Blog_Create
  def initialize(shared=false, scene=nil)
    @shared=shared
    @scene=scene
    @scene=Scene_Blog.new if @scene==nil
    end
  def main
    if @shared==false
if !confirm(p_("Blog", "You do not have a blog. Do you want to create one?"))
  $scene = @scene
  return
end
end
name = ""
loop do
  name = input_text(p_("Blog", "Type a blog name"),flags: 0,text: name,escapable: true)
  break if name == nil || !name.strip.empty?
  alert(p_("Blog", "The blog name cannot be empty."))
end
if name == nil
    $scene = @scene
  return
end
alert(p_("Blog", "Please wait..."))
speech_wait
$blogownerstime=0
begin
blog_id = EltenLink::Blog.create_blog(elten_link, name: name, shared: @shared)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
  $scene = @scene
  return
end
alert(p_("Blog", "The blog has been created."))
speech_wait
if @shared || show_introduction
  $scene = Scene_Blog_Options.new(blog_id, @scene)
else
  $scene = @scene
end
  end

  def show_introduction
    information = EditBox.new(p_("Blog", "Getting started with your blog"), type: EditBox::Flags::ReadOnly | EditBox::Flags::MultiLine, text: p_("Blog", "Your blog uses WordPress, the software that publishes your posts as a website. You can write posts and manage your blog in Elten. You do not need to configure WordPress to start blogging.\n\nA domain is your blog's web address. Your blog already has one; you can change it in the blog settings. The settings also contain My WordPress account, where you can find your WordPress username and set a separate password, and a link to the WordPress admin panel. That panel opens in your browser and offers additional website settings."))
    configure = Button.new(p_("Blog", "Configure blog"))
    back = Button.new(p_("Blog", "Go to blog list"))
    form = Form.new([information, configure, back])
    configure_blog = false
    configure.on(:press) do
      configure_blog = true
      form.resume
    end
    back.on(:press) { form.resume }
    form.accept_button = back
    form.cancel_button = back
    form.wait
    configure_blog
  end
end

class Scene_Blog_Posts
  include BlogTreeNavigation

  SORT_POSTS_BY_BLOG = "blog"
  SORT_POSTS_BY_DATE = "date"
  def initialize(owner,id,categoryselindex=0,postselindex=0,search=nil,page=0, parent: nil)
    @owner=owner
    @id = id
    @categoryselindex = categoryselindex
    @postselindex = postselindex
    @search=search
    @page = [page, 1].max
    @parent = parent
  end

  def main
    @isowner = @id.is_a?(Integer) && (blogowners(@owner) || []).include?(Session.name)
    resume = @resume_posts
    @resume_posts = false
    if resume && @sel && @id.is_a?(Integer)
      update_post_rows
      focus_blog_list
      return browse_posts
    end
    @mentions=[]
    if @id=="MENTIONED" or @id=="NEWMENTIONED"
      begin
      mnts = EltenLink::Blog.list_mentions(elten_link, all: @id=="MENTIONED")
      rescue EltenLink::Error
        mnts=[]
      end
        for source in mnts
          mention=Struct_Blog_Mention.new
          mention.id=source.id
          mention.blog=source.blog
          mention.postid=source.post
          mention.author=source.author
                    mention.time=source.time
                    mention.message=source.message
                    @mentions.push(mention)
                  end
      end
    index = @sel ? @sel.index : @postselindex
    selected = @post[index] if @post
    @sel = TableBox.new(["", p_("Blog", "Author"), p_("Blog", "Comments")], [], index: 0, header: "")
    return unless reload_post_pages
if @post.size==0 and @id=="NEW"
  alert(p_("Blog", "No new comments on your blog."))
  $scene=Scene_Notifications.new
  return
  elsif @post.size==0 and @id=="NEWFOLLOWED"
  alert(p_("Blog", "No new comments on blog posts you follow."))
  $scene=Scene_Notifications.new
  return
  elsif @post.size==0 and @id=="NEWFOLLOWEDBLOGS"
  alert(p_("Blog", "No new posts on followed blogs."))
  $scene=Scene_Notifications.new
  return
  elsif @post.size==0 and @id=="NEWMENTIONED"
  alert(p_("Blog", "No new blog mentions."))
  $scene=Scene_Notifications.new
  return
end
if selected
  restored = @post.index do |post|
    post.id == selected.id && post.owner == selected.owner && post.mention&.id == selected.mention&.id
  end
  index = restored if restored
end
@sel.index = index.clamp(0, [@sel.rows.size - 1, 0].max)
focus_blog_list
@sel.on(:move) {play_sound("file_audio", volume: 50, pitch: 50, pan: @sel.lpos) if @post[@sel.index]!=nil && (@post[@sel.index].audio || @post[@sel.index].audio_url.to_s!="")}
@sel.trigger(:move)
@sel.add_tip(p_("Blog", "Press Shift+Enter on Load more to load up to ten pages at once."))
@sel.bind_context{|menu|context(menu)}
    browse_posts
  end

  def resume_posts
    @resume_posts = true
  end

  def browse_posts
    loop do
      loop_update
      @sel.update
      update
      break if $scene != self
    end
  end

def update
  if key_pressed?(:key_escape) or (key_pressed?(:key_left) and !key_held?(0x10))
    return return_to_blog_parent(@parent) if @parent
    parent = case @id
    when "NEW", "NEWFOLLOWED", "NEWFOLLOWEDBLOGS", "NEWMENTIONED"
      Scene_Notifications.new
    when "FOLLOWED" then Scene_Blog.new(7)
    when "MENTIONED" then Scene_Blog.new(8)
    when -1 then Scene_Blog_List.new
    else Scene_Blog_Main.new(@owner, @categoryselindex)
    end
    return return_to_blog_parent(parent)
  end
  if key_pressed?(:key_enter) or (key_pressed?(:key_right) and !key_held?(0x10))
      bopen(key_held?(0x10) ? 10 : 1)
    end
  end
  def reload_post_pages
    @post = []
    1.upto(@page) do |page|
      load_posts(page)
      return false if $scene != self
      break unless @sel.rows.size > @post.size
    end
    true
  end

  def load_posts(page, jump: false)
    id=@id
    id=0 if @id==-1
    owner = id.to_i.to_s == id.to_s ? @owner : Session.name
    begin
      blogtemp = EltenLink::Blog.posts(elten_link, blog: owner, category_id: id, page: page, search: @search)
    rescue EltenLink::Error
      alert(_("Error"))
      $scene = Scene_Main.new unless jump
      return false
    end
    apply_posts(page, blogtemp.posts, blogtemp.more, jump: jump)
  end

  def load_more_external_posts(count)
    client = elten_link
    pages = []
    begin
      EltenAPI::Tasks.run(title: p_("Blog", "Loading older posts. Press Escape to cancel.")) do |progress, token|
        EltenLink::Blog.each_external_post_page(client, blog: @owner, category_id: @id == -1 ? 0 : @id,
          page: @page + 1, search: @search, count: count, cancellation_token: token) do |result|
          pages << result
          progress.update(pages.size, total: result.more ? count : pages.size)
        end
      end
    rescue EltenAPI::Tasks::Cancelled
      # Keep completed pages just as we do when a later request fails.
    rescue EltenLink::Error
      alert(p_("Blog", "Could not load more posts. Try again later."))
    end
    return if pages.empty? || $scene != self

    apply_posts(@page + pages.size, pages.flat_map(&:posts), pages.last.more)
  end

  def apply_posts(page, posts, more, jump: false)
if jump && posts.empty?
  alert(p_("Blog", "There are no posts on this page."))
  return false
end
@post = [] if jump
first_new_index = @post.size
for source in posts
  post=Struct_Blog_Post.new(source.id)
  post.name = source.name
    post.unread=source.unread
    post.owner=source.owner
    post.audio=source.audio
    post.audio_url=source.audio_url if source.respond_to?(:audio_url)
  post.date=source.date
  post.url=source.url
  post.author=source.author
  post.comments=source.comments
  post.followed=source.followed
  if @id=="MENTIONED" or @id=="NEWMENTIONED"
    for mention in @mentions
      if mention.blog==post.owner && mention.postid==post.id
        post.mention=mention
        @post.push(post.clone)
        end
      end
    else
  @post.push(post)
  end
end
first_new = @post[first_new_index]
if @id == "NEWFOLLOWEDBLOGS" and LocalConfig["BlogPostsSortBy", SORT_POSTS_BY_BLOG, type: :string] == SORT_POSTS_BY_DATE
  first_new = @post.drop(first_new_index).max_by(&:date)
  @post = @post.sort_by { |p| p.date * -1 }
end
@more_posts = more
update_post_rows
@page = page
first_new
end

  def update_post_rows
@sel.rows=@post.map{|s|
tmp=""
tmp+=s.name
if s.mention!=nil
  tmp += " . #{p_("Blog", "Mentioned by")}: #{s.mention.author} (#{s.mention.message})"
end
tmp = EltenAPI::SpeechSequence.new(tmp, EltenAPI::SpeechCommands::SoundCommand.new("listbox_itemfuture", " "+p_("EAPI_Speech", "Future")+" ", "", immediate: true)) if s.date>Time.now.to_i
[tmp,
s.author,
s.comments.to_s
]
}
if @more_posts
  @sel.rows.push([p_("Blog", "Load more"), nil, nil])
end
@sel.setcolumn(@sel.column)
@sel.clear_row_states
new_status=ListBox.item_status("listbox_itemnew", p_("Blog", "New"), p_("Blog", "New"))
@post.each_with_index do |post, i|
  @sel.set_row_state(i, new_status) if post.unread
end
end

  def bopen(pages = 1)
    if @sel.index < @post.size
      $scene = Scene_Blog_Read.new(@post[@sel.index], @id, @categoryselindex, @sel.index, self, @page, @search)
    elsif @sel.index < @sel.rows.size
      if @id.is_a?(Integer) && @owner.to_s.start_with?("[*")
        first_new = load_more_external_posts(pages)
      else
        first_new = nil
        pages.times do
          loaded = load_posts(@page + 1)
          return if $scene != self
          first_new ||= loaded
          break unless @more_posts
        end
      end
      return if $scene != self
      @sel.index = @post.index(first_new) || [@sel.rows.size - 1, 0].max
      @sel.focus(announce_header: false)
      @sel.trigger(:move)
    end
  end

  def postdelete
    confirm(p_("Blog", "Are you sure you want to delete post %{post}?")%{ :post => @post[@sel.index].name}) {
    begin
    EltenLink::Blog.delete_post(elten_link, blog: @owner, post_id: @post[@sel.index].id)
    rescue EltenLink::Error => error
      alert(error.wordpress_reason || error.code || _("Error"))
    else
      alert(p_("Blog", "Post deleted"))
      @post.delete_at(@sel.index)
      @sel.rows.delete_at(@sel.index)
      @sel.reload
    end
    speech_wait
    @sel.focus
    }
    end
  def context(menu)
    menu.option(p_("Blog", "Select")) {
      bopen
    }
    if @id.is_a?(Integer)
      menu.option(p_("Blog", "Go to page")) {
        page = input_text(p_("Blog", "Page number"), flags: EditBox::Flags::Numbers, text: @page.to_s, escapable: true)
        next if page.nil? || page.empty?
        if page.to_i < 1
          alert(p_("Blog", "Enter a page number greater than zero."))
        elsif load_posts(page.to_i, jump: true)
          @sel.index = 0
          @sel.focus
        end
      }
    end
    if @post.size>0 && @sel.index < @post.size
      if @isowner
    menu.option(p_("Blog", "Edit"), nil, "e") {
      $scene = Scene_Blog_PostEditor.new(@owner,@post[@sel.index].id,@id,@categoryselindex,@sel.index, return_scene: self)
    }
    menu.option(p_("Blog", "Move to another blog")) {
      $scene = Scene_Blog_Post_Move.new(@owner,@id,@post[@sel.index].id,@categoryselindex,@sel.index, return_scene: self)
    }
    menu.option(_("Delete"), nil, :del) {
      postdelete
    }
  end
  if @id == "NEWFOLLOWEDBLOGS"
    if LocalConfig["BlogPostsSortBy", SORT_POSTS_BY_BLOG, type: :string] == SORT_POSTS_BY_BLOG
      opt = p_("Blog", "Sort posts by date")
    else
      opt = p_("Blog", "Sort posts by blog")
    end
    menu.option(opt) {
    if LocalConfig["BlogPostsSortBy", SORT_POSTS_BY_BLOG, type: :string] == SORT_POSTS_BY_BLOG
      LocalConfig["BlogPostsSortBy"] = SORT_POSTS_BY_DATE
      info = p_("Blog", "Posts sorted by date.")
    else
      LocalConfig["BlogPostsSortBy"] = SORT_POSTS_BY_BLOG
      info = p_("Blog", "Posts sorted by blog.")
    end
    next unless reload_post_pages
    @sel.index = @sel.index.clamp(0, [@sel.rows.size - 1, 0].max)
    alert(info)
    }
    end # if @id=="NEWFOLLOWEDBLOGS"
  menu.option(p_("Blog", "Mention post"), nil, "w") {
        users = []
        begin
          users = EltenLink::Contacts.added_me(elten_link)
        rescue EltenLink::Error
          alert(_("Error"))
          next
        end
        if users.size == 0
          alert(p_("Blog", "Nobody added you to their contact list."))
          next
        end
        form = Form.new([lst_users = ListBox.new(users, header: p_("Blog", "Users to mention"), index: 0, flags: ListBox::Flags::MultiSelection), EditBox.new(p_("Blog", "Message"), type: 0, text: "", quiet: true), btn_mentionOK = Button.new(p_("Blog", "Mention post")), Button.new(_("Cancel"))])
        form.hide(btn_mentionOK)
        lst_users.on(:multiselection_changed) {
          if lst_users.multiselections.size <= 0
            form.hide(btn_mentionOK)
          else
            form.show(btn_mentionOK)
          end
        }
        loop do
          loop_update
          form.update
          if key_pressed?(:key_escape) or ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 3)
            loop_update
            @sel.focus
            break
          end
          if btn_mentionOK.pressed? || main_shortcut_pressed?(:enter)
            selections = lst_users.multiselections
            next if selections.empty?
            begin
              selected_users = selections.map { |index| users[index] }
              EltenLink::Blog.send_mentions(elten_link, users: selected_users, message: form.fields[1].text, blog: @post[@sel.index].owner, post_id: @post[@sel.index].id)
            rescue EltenLink::Error
              alert(_("Error"))
            else
              @sel.focus
              alert(np_("Blog", "The mention has been sent.", "The mentions have been sent.", selections.size))
              break
            end
          end
        end
      }
  post = @post[@sel.index]
  if Session.logged? && (post.followed==true || !post.owner.to_s.start_with?("[*"))
    opt=post.followed==true ? p_("Blog", "Unfollow this post") : p_("Blog", "Follow this post")
    menu.option(opt, nil, "l") {
      next if post.followed==false && !requires_premiumpackage("courier")
      begin
        if post.followed==true
          EltenLink::Blog.unfollow_post(elten_link, blog: post.owner, post_id: post.id)
        else
          EltenLink::Blog.follow_post(elten_link, blog: post.owner, post_id: post.id)
        end
      rescue EltenLink::Error
        alert(_("Error"))
      else
        if post.followed==true
          post.followed=false
          alert(p_("Blog", "You are no longer following this post"))
        else
          post.followed=true
          alert(p_("Blog", "Post followed"))
        end
      end
    }
  end
  menu.option(p_("Blog", "Copy post URL"), nil, "c") {
  Clipboard.text=@post[@sel.index].url
  alert(p_("Blog", "Post URL copied to clipboard"))
  }
  end
if @isowner and @id != "NEW" and @id != "FOLLOWED" and @id != "NEWFOLLOWED"
  menu.option(p_("Blog", "New post"), nil, "n") {
$scene = Scene_Blog_PostEditor.new(@owner,0,@id,@categoryselindex, return_scene: self)
}
end
        end
end
  
class Scene_Blog_Read
  def self.draft_key(blog, post_id)
    Digest::SHA256.hexdigest(JSON.generate([blog.to_s.downcase, post_id.to_i]))
  end

  def initialize(post,category,categoryselindex=0,postselindex=0,scene=nil,page=0,search=nil,first_unread: false)
    @post=post
    @category = category
        @categoryselindex = categoryselindex
    @postselindex = postselindex
    @scene=scene
@page=page
@search=search
@first_unread=first_unread
    @isowner=(blogowners(post.owner)||"").include?(Session.name)
          end
  def main
  begin
    blogtemp = EltenLink::Blog.read_post(elten_link, blog: @post.owner, post_id: @post.id)
  rescue EltenLink::Error => error
    report_post_load_error(error)
    $scene = @scene || Scene_Blog_Main.new(@post.owner)
    return
  end
if @post.mention!=nil
  EltenLink::Blog.read_mention(elten_link, mention_id: @post.mention.id)
  end
@knownposts=blogtemp.known_posts
@comments=blogtemp.comments_open ? 1 : 0
@iseltenblog=blogtemp.is_elten_blog
if @post.followed.nil? && Session.logged?
  begin
    @post.followed=EltenLink::Blog.post_followed?(elten_link, blog: @post.owner, post_id: @post.id)
  rescue EltenLink::Error => e
    Log.warning("Cannot determine blog post follow state: #{e.message}")
  end
end
@comments=0 if @iseltenblog==false
text = ""
@posts = []
blogtemp.entries.each_with_index do |source, i|
  @posts[i] = Struct_Blog_Post.new
  @posts[i].id = source.id
  @posts[i].iseltenuser = source.iseltenuser
  @posts[i].author = source.author
  @posts[i].date = source.date
  @posts[i].moddate = source.moddate
  @posts[i].audio_url = source.audio_url
  @posts[i].excerpt = source.excerpt
  @posts[i].text = source.text
end
@postcur = 0
@fields = []
fdate=""
comments_count = @posts.size - 1
if @scene.is_a?(Scene_Blog_Posts) && !@posts.empty?
  @post.comments = comments_count
  @post.unread = false
end
for i in 0..@posts.size-1
field_index=(i==0?i:(i+2))
@fields[field_index] = EditBox.new(@posts[i].author,type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly|EditBox::Flags::HTML,text: format(@posts[i], i, comments_count),quiet: true)
@fields[field_index].audio_url=@posts[i].audio_url if @posts[i].audio_url.to_s!="" && @posts[i].text.to_s.delete(" \r\n")==""
if i==0
  date = Time.now
  begin
date = Time.at(@posts[0].date)
    rescue Exception
  end
  fdate = format_date(date)
  end
end
@fields[2]=nil
if @posts[0]!=nil
if post_has_text?(@posts[0]) && @posts[0].audio_url!=""
  @fields[2] = EditBox.new(@posts[0].author,type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly|EditBox::Flags::HTML,text: "",quiet: true)
  @fields[2].audio_url = @posts[0].audio_url
elsif @posts[0].audio_url!=""
  @fields[0].audio_url = @posts[0].audio_url
  end
@fields[1] = MediaFinders.button(@posts[0].text) { @form }
else
  if @scene == nil
    $scene = Scene_Blog_Posts.new(@post.owner,@category,@categoryselindex,@postselindex, @search, @page)
  else
    $scene = @scene
    end
  return
end
if Session.logged?
  @comment_field = EditBox.new(p_("Blog", "Your comment"), type: EditBox::Flags::MultiLine, text: @comment_field&.text.to_s, quiet: true)
  if @comments != 0
    @comment_draft ||= Draft.new(self.class.draft_key(@post.owner, @post.id),
      config_key: "BlogCommentsDrafts", collection: "blog_comment_drafts")
    data = @comment_draft.restore({ "text" => @comment_field.text })
    @comment_field.set_text(data["text"]) if @comment_field.text != data["text"]
  end
  @fields.push(@comment_field)
else
  @fields.push(nil)
  end
@fields.push(nil)
if @isowner
@fields.push(Button.new(p_("Blog", "Edit your post")))
else
  @fields.push(nil)
  end
@fields.push(Button.new(p_("Blog", "Return")))
@postcur = first_unread_comment_field || 0 if @first_unread
@form = Form.new(@fields,index: @postcur,quiet: true)
if @comments==0
  @form.fields[-3]=nil
  @form.fields[-4]=nil
end
@form.bind_context(p_("Blog", "Blogs")){|menu|context(menu)}
@comment_draft.bind(@form, @comment_field) { { "text" => @comment_field.text } } if @comment_draft && @comments != 0
@form.focus
loop do
  loop_update
  @form.update
  update
  comment_field = @form.fields[-4]
  if comment_field
    if comment_field.text_len.zero?
      @form.fields[-3] = nil if @form.fields[-3]
    else
      @form.fields[-3] ||= Button.new(p_("Blog", "Send"))
    end
  end
  break if $scene != self
  end
end
def update
  if ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and @form.index == @form.fields.size - 3) or (key_pressed?(:key_enter) and key_held?(0x11) and @form.index==@form.fields.size-4)
    @form.fields[@form.fields.size - 4]
    txt = @form.fields[@form.fields.size - 4].text
    if txt.size == 0 or txt == "\r\n"
      alert(_("Error"))
      return
    end
    begin
      comment_status = EltenLink::Blog.create_comment(elten_link, blog: @post.owner, post_id: @post.id, content: txt)
    rescue EltenLink::Error => error
      reason = error.wordpress_reason || error.code || error.message
      alert(p_("Blog", "Could not create the comment: %{error}") % { error: reason })
    else
      @comment_field.set_text("")
      @comment_draft&.sent
      if comment_status == "hold"
        alert(p_("Blog", "The comment has been submitted and is awaiting moderation."))
      else
        alert(p_("Blog", "The comment has been added."))
      end
      main
      return
    end
  end
if (key_pressed?(:key_enter) or key_pressed?(:key_space)) and @form.index == @form.fields.size - 2
  return if !confirm_comment_discard
  @form.fields[0]
  txt = @form.fields[0].text
    $scene = Scene_Blog_PostEditor.new(@post.owner,@post.id,@category,@categoryselindex,@postselindex, return_scene: (@scene if @scene.is_a?(Scene_Blog_Posts)))
    end
  if key_pressed?(:key_escape) or ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and @form.index == @form.fields.size - 1)
  if confirm_comment_discard
if @scene == nil
    $scene = Scene_Blog_Posts.new(@post.owner,@category,@categoryselindex,@postselindex, @search, @page)
  else
    @scene.resume_posts if @scene.is_a?(Scene_Blog_Posts)
    $scene = @scene
    end
    end
  end
end
private def report_post_load_error(error)
  return if error.code == "cancelled"

  Log.warning("Blog post load failed: #{error.code}, status=#{error.status || 'unknown'}")
  message = case error.code
            when "blogs.post_not_found"
              p_("Blog", "The blog post is unavailable. It may have been deleted or you may not have access to it.")
            when "network_error"
              p_("Blog", "Could not load this blog post. Check your internet connection and try again.")
            when "timeout"
              p_("Blog", "The server took too long to respond. Try opening the blog post again.")
            when "invalid_json"
              p_("Blog", "Could not load this blog post. The server returned an invalid response.")
            when "auth.unauthorized"
              p_("Blog", "Please sign in again to open this blog post.")
            else
              p_("Blog", "Could not load this blog post. Please try again later.")
            end
  alert(message)
end

def first_unread_comment_field
  entry_index = [@knownposts, 1].max
  entry_index + 2 if entry_index < @posts.size
end

def confirm_comment_discard
  @comment_draft == nil || @comment_draft.close
end
def format(post, comment_number, comments_count)
   date=Time.now
  begin
    date=Time.at(post.date)
  rescue Exception
  end 
  text=post.text
  if text.delete(" \r\n")=="" && post.audio_url!=""
    text=p_("EAPI_Form", "Media")
    end
  text += "\n\n" + format_date(date)
  text += "\n#{comment_number}/#{comments_count}" if comment_number > 0
  text
  end
def post_has_text?(post)
  post!=nil && post.text.to_s.delete(" \r\n")!=""
end
def context(menu)
  ind=-1
  if @form.index<@posts.size+2 && (@form.index!=1 || @posts.size!=1)
      ind=@form.index-2
    ind=0 if ind<0
    pst=@posts[ind]
    if @iseltenblog && pst.iseltenuser
    menu.useroption(pst.author)
    end
  end
  if @post.mention!=nil
      menu.submenu(p_("Blog", "Received mention")) {|m|
      m.option(p_("Blog", "Show mention"), nil, "/") {
      input_text(p_("Blog", "Mention from %{user}")%{:user=>@post.mention.author}, flags: EditBox::Flags::ReadOnly, text: @post.mention.message, escapable: true)
      }
      m.option(p_("Blog", "Reply to the user who mentioned you"), nil, "?") {
      reply_to_mention
      }
      if ["mention", "message"].include?(LocalConfig["MentionReplyType", "", type: :string])
      m.option(p_("Blog", "Reply to mention as...")) {
      reply_to_mention(true)
      }
      end
      }
    end
    if @iseltenblog && Session.logged?
      menu.option(p_("Blog", "Mention post"), nil, "w") {
        mention
      }
    end
    if Session.logged? && (@post.followed==true || (@iseltenblog && @post.followed==false))
      opt=@post.followed==true ? p_("Blog", "Unfollow this post") : p_("Blog", "Follow this post")
      menu.option(opt, nil, "l") {
        next if @post.followed==false && !requires_premiumpackage("courier")
        begin
          if @post.followed==true
            EltenLink::Blog.unfollow_post(elten_link, blog: @post.owner, post_id: @post.id)
          else
            EltenLink::Blog.follow_post(elten_link, blog: @post.owner, post_id: @post.id)
          end
        rescue EltenLink::Error
          alert(_("Error"))
        else
          if @post.followed==true
            @post.followed=false
            alert(p_("Blog", "You are no longer following this post"))
          else
            @post.followed=true
            alert(p_("Blog", "Post followed"))
          end
        end
      }
    end
    menu.submenu(p_("Blog", "Navigation")) {|m|
    m.option(p_("Blog", "Go to post"), nil, ",") {
          @form.index=@postcur=0
      @form.focus
    }
    m.option(p_("Blog", "Go to last comment"), nil, ".") {
      @form.index=@postcur=@form.fields.size-5
      @form.focus
    }
    if (field = first_unread_comment_field)
        m.option(p_("Blog", "Go to first unread comment"), nil, "u") {
      @form.index=@postcur=field
      @form.focus
    }
    end
    }
    if @comments!=0
      menu.option(p_("Blog", "Write a comment"), nil, "n") {
      @form.index=@postcur=@form.fields.size-4
      @form.focus
      }
      end
    if ind>0 and @isowner
    menu.option(p_("Blog", "Delete this comment")) {
         confirm(p_("Blog", "Are you sure you want to delete this comment?")) {
         begin
         EltenLink::Blog.comment_delete(elten_link, blog: @post.owner, comment_id: @posts[ind].id)
         rescue EltenLink::Error => error
           alert(p_("Blog", "Could not delete the comment: %{error}") % { error: error.message })
         else
         main
         end
         }
    }
    end
  end
  def reply_to_mention(select_type=false)
    to=@post.mention.author
    subj="RE: "+@post.name
    text="\r\n-- (#{to}):\r\n#{@post.mention.message}\r\n--\r\n"
    begin
      users=EltenLink::Contacts.added_me(elten_link)
    rescue EltenLink::Error
      alert(_("Error"))
      return
    end
    if !users.include?(to)
      insert_scene(Scene_Messages_New.new(to, subj, text, Scene_Main.new, cursor_at_start: true))
      return
    end
    reply_type=LocalConfig["MentionReplyType", "", type: :string]
    if select_type || !["mention", "message"].include?(reply_type)
      selection=selector([p_("Blog", "Mention"), p_("Blog", "Private message")], header: p_("Blog", "Reply to mention as..."), start_index: reply_type=="message" ? 1 : 0, cancel_index: -1)
      return if selection==-1
      reply_type=["mention", "message"][selection]
      LocalConfig["MentionReplyType"]=reply_type
    end
    if reply_type=="message"
      insert_scene(Scene_Messages_New.new(to, subj, text, Scene_Main.new, cursor_at_start: true))
      return
    end
    message=input_text(p_("Blog", "Message"), flags: 0, text: "", escapable: true)
    if message!=nil && message!=""
      begin
        EltenLink::Blog.send_mention(elten_link, user: to, message: message, blog: @post.mention.blog, post_id: @post.mention.postid)
      rescue EltenLink::Error => e
        if e.code.to_s.end_with?(".mention_not_allowed")
          insert_scene(Scene_Messages_New.new(to, subj, message+text, Scene_Main.new))
        else
          alert(_("Error"))
        end
      else
        alert(p_("Blog", "The mention has been sent."))
      end
    end
  end
  def mention
    users = []
    begin
      users = EltenLink::Contacts.added_me(elten_link)
    rescue EltenLink::Error
      alert(_("Error"))
      return
    end
    if users.size == 0
      alert(p_("Blog", "Nobody added you to their contact list."))
      return
    end
    form = Form.new([lst_users = ListBox.new(users, header: p_("Blog", "Users to mention"), index: 0, flags: ListBox::Flags::MultiSelection), EditBox.new(p_("Blog", "Message"), type: 0, text: "", quiet: true), btn_mentionOK = Button.new(p_("Blog", "Mention post")), Button.new(_("Cancel"))])
    form.hide(btn_mentionOK)
    lst_users.on(:multiselection_changed) {
      if lst_users.multiselections.size <= 0
        form.hide(btn_mentionOK)
      else
        form.show(btn_mentionOK)
      end
    }
    loop do
      loop_update
      form.update
      if key_pressed?(:key_escape) or ((key_pressed?(:key_enter) or key_pressed?(:key_space)) and form.index == 3)
        loop_update
        @form.focus
        break
      end
      if btn_mentionOK.pressed? || main_shortcut_pressed?(:enter)
        selections = lst_users.multiselections
        next if selections.empty?
        begin
          selected_users = selections.map { |index| users[index] }
          EltenLink::Blog.send_mentions(elten_link, users: selected_users, message: form.fields[1].text, blog: @post.owner, post_id: @post.id)
        rescue EltenLink::Error
          alert(_("Error"))
        else
          @form.focus
          alert(np_("Blog", "The mention has been sent.", "The mentions have been sent.", selections.size))
          break
        end
      end
    end
  end
end
  




class Scene_Blog_List
  include BlogTreeNavigation

  def initialize(type=0, scene=nil, blog=nil, list_name: nil)
    @type = type
    @scene = scene
    @blog = blog
    @list_name = list_name
  end
  def main
index = @sel&.index || 0
@sel = TableBox.new([nil,nil,p_("Blog", "Author"), p_("Blog", "Posts"), p_("Blog", "Comments"), p_("Blog", "Last post")],[],index: 0,header: p_("Blog", "Blogs list"))
@sel.bind_context{|menu|context(menu)}
refresh(index)
return if $scene != self
focus_blog_list
loop do
  loop_update
  @sel.update
  update
  break if $scene != self
  end
end
private def leave_blog_list
  parent = @scene || Scene_Blog.new(@type.is_a?(Integer) ? @type + 1 : 0)
  return_to_blog_parent(parent)
end

def update
  if key_pressed?(:key_escape) or (!key_held?(0x10)&&key_pressed?(:key_left))
    return leave_blog_list
  end
  if (key_pressed?(:key_enter) || key_pressed?(:key_right)) && !key_held?(0x10) && !@blogs.empty?
    open_blog
  end
end

def open_blog
  $scene = Scene_Blog_Main.new(@blogs[@sel.index].id, 0, self).enter_from_blog_tree
end

def blogfollowers
             $scene = Scene_Blog_Followers.new(@blogs[@sel.index].id,$scene)
end
def blogcoworkers
    owners=blogowners(@blogs[@sel.index].id)
  selt=owners
  sel=ListBox.new(selt,header: p_("Blog", "Contributors"), index: 0, flags: 0, quiet: false)
  sel.bind_context{|menu|
  menu.useroption(owners[sel.index])
  if blogowners(@blogs[@sel.index].id)[0]==Session.name   and @blogs[@sel.index].id[0..0]=="["
  menu.option(p_("Blog", "Add contributor"), nil, "n") {
                cow=input_user(p_("Blog", "Which user do you want to add to this blog?"))
              if cow!=nil
                  EltenLink::Blog.add_coworker(elten_link, blog: @blogs[@sel.index].id, user: cow)
                  $blogownerstime=0
                  owners=blogowners(@blogs[@sel.index].id)
                  sel.options=selt=owners
                  sel.focus
                end
  }
  if sel.index>0
    menu.option(p_("Blog", "Remove contributor"), nil, :del) {
                    confirm(p_("Blog", "Are you sure you want to remove this contributor?")) {
EltenLink::Blog.remove_coworker(elten_link, blog: @blogs[@sel.index].id, user: owners[sel.index])                
$blogownerstime=0
owners=blogowners(@blogs[@sel.index].id)
                  sel.options=selt=owners
                  sel.focus
                }
  }
    end
  end
  }
  loop do
    loop_update
    sel.update
    break if key_pressed?(:key_escape) or key_pressed?(:key_left)
  end
  @sel.focus
  loop_update
end
def blogdelete
    confirm(p_("Blog", "Are you sure you want to delete the blog %{name}?")%{:name=>@blogs[@sel.index].name}) {
    confirm(p_("Blog", "All posts written on this blog will be lost. Are you sure you want to continue?")) {
  begin
  EltenLink::Blog.delete_blog(elten_link, blog: @blogs[@sel.index].id)
  rescue EltenLink::Error => error
    alert(error.wordpress_reason || error.code || _("Error"))
    return
  end
  alert(p_("Blog", "Blog deleted"))
  return main
  }
  } 
end
def refresh(index = @sel.index)
selected = @blogs[index] if @blogs
@blogs=[]
  sel = []
  if @blog==:library
    begin
    bt=EltenLink::Blog.library_list(elten_link)
    rescue EltenLink::Error
      return
    end
    for source in bt
      b=Struct_Blog_Blog.new
      b.id=source.id
      b.library_user = source.library_user
b.lang=source.lang
b.name=source.name
b.description=source.user_description+"\n"+source.description
b.url=source.url
b.followed=false
b.library=true
b.owners=[]
  b.elten=false
  b.lastpost=0
    b.cnt_posts=0
  b.cnt_comments=0
  @blogs.push(b)
sel.push([b.name, b.description, b.id[2..-2], nil, nil, nil])
      end
  elsif @blog.is_a?(String)
    begin
    bt = EltenLink::Blog.details(elten_link, blog: @blog)
    rescue EltenLink::Error
      return
    end
    b=Struct_Blog_Blog.new
  b.id=@blog
  b.name=bt.name
  b.cnt_posts=0
  b.cnt_comments=0
  b.url=bt.url
  b.lastpost=0
  b.description=bt.description
  b.followed=false
  b.lang=""
  b.owners=[]
  b.elten=false
  b.library=bt.library
  @blogs.push(b)
    sel.push([b.name, b.description, @blog[2..-2], nil, nil, nil])
    else
    owner = @type if @type.is_a?(String)
    orderby = @type unless owner
    begin
      blogtemp = EltenLink::Blog.list(elten_link, owner: owner, orderby: orderby)
    rescue EltenLink::Error => error
      report_blog_list_error(error, orderby) unless error.code == "cancelled"
      return leave_blog_list
    end
   knownlanguages = Session.languages.split(",").map{|lg|lg.upcase}
items=blogtemp.size
if @scene && !@scene.is_a?(Scene_Blog) && items==0
  alert(p_("Blog", "No blogs found"))
  $scene=@scene
  return
  end
for source in blogtemp
  b=Struct_Blog_Blog.new
  b.id=source.id
  b.name=source.name
  b.cnt_posts=source.cnt_posts
  b.cnt_comments=source.cnt_comments
  b.url=source.url
  b.lastpost=source.lastpost
  b.description=source.description
  b.followed=source.followed
  b.lang=source.lang
  b.elten=true
    @blogs.push(b) if LocalConfig["BlogShowUnknownLanguages", true, type: :bool] || knownlanguages.size==0 || knownlanguages.include?(b.lang[0..1].upcase) || (@type.is_a?(String) || @type==3)
end
for b in @blogs
  bo=blogowners(b.id)
  bo=[bo] if bo.is_a?(String)
  b.owners=bo
    o=b.owners.join(", ")
  tm=Time.at(b.lastpost)
  date=format_date(tm, false, true)
  sel.push([b.name, b.description, o, b.cnt_posts.to_s, b.cnt_comments.to_s, date])
end
end
@sel.rows=sel
@sel.reload
if selected
  restored = @blogs.index { |blog| blog.id == selected.id }
  index = restored if restored
end
@sel.index = index.clamp(0, [@blogs.size - 1, 0].max)
end
private def report_blog_list_error(error, orderby)
  Log.warning("Blog list load failed: orderby=#{orderby || 'owner'}, code=#{error.code}, status=#{error.status || 'unknown'}")
  message = case error.code
            when "network_error"
              p_("Blog", "Could not load %{list}. Check your internet connection and try again.")
            when "timeout"
              p_("Blog", "The server took too long to respond. Try loading %{list} again.")
            when "invalid_json"
              p_("Blog", "Could not load %{list}. The server returned an invalid response.")
            when "auth.unauthorized"
              p_("Blog", "Please sign in again to load %{list}.")
            else
              p_("Blog", "Could not load %{list}. Please try again later.")
            end
  alert(message % { list: @list_name || p_("Blog", "Blogs list") })
end

def addlib(blog)
    langs=[]
  langsmapping=[]
  lnindex=0
  for lk in Lists.langs.keys.sort{|a,b|polsorter(Lists.langs[a]['name'],Lists.langs[b]['name'])}
    langsmapping.push(lk)
    l=Lists.langs[lk]
    langs.push(l['name']+"( "+l['nativeName']+")")
    lnindex=langs.size-1 if lk[0..1].downcase==Configuration.language[0..1].downcase
    end
  form = Form.new([
  edt_description = EditBox.new(p_("Blog", "Blog description"), type: 0, text: "", quiet: true),
  lst_lang = ListBox.new(langs, header: p_("Blog", "Blog language"), index: lnindex),
  btn_add = Button.new(p_("Blog", "Add")),
  btn_cancel = Button.new(_("Cancel"))
  ], index: 0, silent: false, quiet: true)
  btn_cancel.on(:press) {form.resume}
  btn_add.on(:press) {
  langid = lst_lang.index
  if langid>=0
    l=langsmapping[langid]
    begin
      EltenLink::Blog.library_add(elten_link, blog: blog.id, lang: l, description: edt_description.text)
    rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Blog", "Blog added to library"))
      blog.library=true
      end
    end
    form.resume
    }
    form.wait
  end
      def context(menu)
        if @blogs.size>0
b=@blogs[@sel.index].owners
blog=@blogs[@sel.index]
if blog.elten
b.each{|u| menu.useroption(u)}
end
menu.option(p_("Blog", "Open")) {
  open_blog
}
menu.option(p_("Blog", "Show all posts"), nil, :shift_enter) {
  $scene = Scene_Blog_Posts.new(@blogs[@sel.index].id, -1, parent: self).enter_from_blog_tree
}
menu.option(p_("Blog", "Search"), nil, "f") {
phrase = input_text(p_("Blog", "Enter text to search"), flags: 0, text: "", escapable: true)
if phrase!=nil
  $scene = Scene_Blog_Posts.new(@blogs[@sel.index].id, -1, 0, 0, phrase, parent: self)
else
  @sel.focus
end
}
if blog.elten
if b.include?(Session.name)
  menu.option(p_("Blog", "Blog options"), nil, "e") {
  $scene=Scene_Blog_Options.new(@blogs[@sel.index].id, $scene)
  }
  menu.option(p_("Blog", "Followers")) {
  blogfollowers
  }
  menu.option(p_("Blog", "Contributors")) {
  blogcoworkers
  }
    if b[0]!=Session.name && b!=Session.name
    menu.option(p_("Blog", "Leave")) {
    confirm(p_("Blog", "Are you sure you want to stop contributing to this blog?")) {
    begin
      EltenLink::Blog.leave_coworkers(elten_link, blog: @blogs[@sel.index].id)
    rescue EltenLink::Error => error
      alert(error.wordpress_reason || error.code || _("Error"))
    else
    alert(p_("Blog", "Blog left"))
  end
    refresh
    @sel.focus if $scene == self
    }
    }
    end
      menu.option(p_("Blog", "Recategorize")) {
  $scene = Scene_Blog_Recategorize.new(@blogs[@sel.index].id,$scene)
  }
  if b[0]==Session.name
  menu.option(p_("Blog", "Delete this blog")) {
  blogdelete
  }
  end
  end
isf = @blogs[@sel.index].followed
s=""
if isf == true
  s=p_("Blog", "Remove from the followed blogs")
else
  s=p_("Blog", "Add to followed blogs")
end
menu.option(s, nil, "l") {
if isf == false
begin
EltenLink::Blog.follow(elten_link, blog: @blogs[@sel.index].id)
rescue EltenLink::Error
  alert(_("Error"))
else
    @blogs[@sel.index].followed=true
  confirm(p_("Blog", "You are now following this blog. Do you want to mark all of its existing posts as read so that they do not appear in What's New?")) do
    begin
      EltenLink::Blog.mark_as_read(elten_link, blog: @blogs[@sel.index].id)
    rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Blog", "The blog has been marked as read."))
      end
    end
end
else
begin
  EltenLink::Blog.unfollow(elten_link, blog: @blogs[@sel.index].id)
rescue EltenLink::Error
  alert(_("Error"))
else
  alert(p_("Blog", "Removed from the followed blogs."))
  @blogs[@sel.index].followed=false
end
end
}
end
if !blog.library
  menu.option(p_("Blog", "Add to Elten library")) {
  addlib(blog)
  @sel.focus
  }
elsif blog.library && (blog.library_user==Session.name)
  menu.option(p_("Blog", "Delete from Elten library"), nil, :del) {
  confirm(p_("Blog", "Are you sure you want to delete blog %{blog} from Elten library?")%{ :blog => blog.name}) {
  EltenLink::Blog.library_delete(elten_link, blog: blog.id)
  }
  refresh
  @sel.focus
  }
  end
menu.option(p_("Blog", "Add this blog to quick actions"), nil, "q") {
if QuickActions.create(Scene_Blog_Main, @blogs[@sel.index].name+" (#{p_("Blog", "Blog")})", [@blogs[@sel.index].id])
alert(p_("Blog", "Blog added to quick actions"), false)
else
alert(_("Error"))
end
}
menu.option(p_("Blog", "Copy blog URL"), nil, "c") {
Clipboard.text=@blogs[@sel.index].url
alert(p_("Blog", "Blog URL copied to clipboard"))
}
if blog.elten
menu.option(p_("Blog", "Mark the blog as read"), nil, "w") {
confirm(p_("Blog", "All posts on this blog will be marked as read. Do you want to continue?")) do
    begin
      EltenLink::Blog.mark_as_read(elten_link, blog: @blogs[@sel.index].id)
    rescue EltenLink::Error
      alert(_("Error"))
    else
      alert(p_("Blog", "The blog has been marked as read."))
    end
    end
}
end
end
menu.option(p_("Blog", "Create new blog"), nil, "n") {
  begin
    managed = EltenLink::Blog.managed(elten_link)
  rescue EltenLink::Error
    alert(_("Error"))
    next
  end
  next if !managed.empty? && !requires_premiumpackage("scribe")

  $scene = Scene_Blog_Create.new(true, $scene)
}
if !@type.is_a?(String)
if Session.languages.size>0
         s=p_("Blog", "Show blogs in unknown languages")
      s=p_("Blog", "Hide blogs in unknown languages") if LocalConfig['BlogShowUnknownLanguages', true, type: :bool]
      menu.option(s) {
      LocalConfig['BlogShowUnknownLanguages'] = !LocalConfig['BlogShowUnknownLanguages', true, type: :bool]
refresh
@sel.focus if $scene == self
      }
    end
    end
menu.option(_("Refresh"), nil, "r") {
refresh
@sel.focus if $scene == self
}
end
end

class Scene_Blog_Profile
  def initialize(scene=nil)
    @scene=scene
    end
  def main
    begin
    profile = EltenLink::Blog.profile_get(elten_link)
    rescue EltenLink::Error
      alert(_("Error"))
      $scene=Scene_Main.new
      return
    end
    @form = Form.new([
    EditBox.new(p_("Blog", "WordPress username"), type: EditBox::Flags::ReadOnly, text: profile['user_login'], quiet: true),
    Button.new(p_("Blog", "Set new WordPress password")),
    EditBox.new(p_("Blog", "First name"), type: 0, text: profile['first_name'], quiet: true),
    EditBox.new(p_("Blog", "Last name"), type: 0, text: profile['last_name'], quiet: true),
    EditBox.new(p_("Blog", "Nickname"), type: 0, text: profile['nickname'], quiet: true),
    EditBox.new(p_("Blog", "Display name"), type: 0, text: profile['display_name'], quiet: true),
    EditBox.new(p_("Blog", "User description"), type: EditBox::Flags::MultiLine, text: profile['description'], quiet: true),
    Button.new(_("Save")),
    Button.new(_("Cancel"))
    ])
    loop do
      loop_update
      @form.update
      break if key_pressed?(:key_escape) or @form.fields[8].pressed?
      if @form.fields[7].pressed?
        j={}
        j['first_name']=@form.fields[2].text
        j['last_name']=@form.fields[3].text
        j['nickname']=@form.fields[4].text
        j['display_name']=@form.fields[5].text
        j['description']=@form.fields[6].text
        if j['display_name']!=""
        begin
        EltenLink::Blog.profile_set(elten_link, profile: j)
        rescue EltenLink::Error => error
          alert(error.wordpress_reason || error.code || _("Error"))
        else
          alert(_("Saved"))
                            speech_wait
        break
        end
        end
      end
      if @form.fields[1].pressed?
        ps=input_text(p_("Blog", "Your Elten Password"), flags: EditBox::Flags::Password,text: "",escapable: true)
        if ps!=nil
          nps=""
          rps=""
          m=nil
          suc=false
          until suc
            t=p_("Blog", "New WordPress password")
            t=m+"\r\n"+t if m!=nil
          nps=input_text(p_("Blog", t), flags: EditBox::Flags::Password,text: "",escapable: true)
          rps=input_text(p_("Blog", "Repeat new WordPress password"), flags: EditBox::Flags::Password,text: "",escapable: true) if nps!=nil
          break if nps==nil or rps==nil
          if rps==nps
            if rps.size<6
              m=p_("Blog", "WordPress password must be at least 6 characters long.")
            else
              suc=true
              end
          else
            m=p_("Blog", "Entered passwords are different.")
            end
        end
        if nps!=nil and rps!=nil
begin
EltenLink::Blog.profile_change_password(elten_link, elten_password: ps, wordpress_password: rps)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
else
  alert(_("Saved"))
end
speech_wait
          end
        end
                @form.focus
        end
    end
    if @scene==nil
      $scene=Scene_Main.new
    else
      $scene=@scene
      end
    end
  end

class Scene_Blog_Recategorize
  def initialize(searchname,scene=nil)
    @searchname=searchname
    @scene=scene
    @scene||=Scene_Blog.new
    end
  def main
begin
    blogtemp = EltenLink::Blog.categories(elten_link, blog: @searchname)
rescue EltenLink::Error
  alert(_("Error"))
  $scene = @scene
  return
end
categoryids = []
categorynames = []
blogtemp.categories.each_with_index do |category, i|
  categoryids[i] = category.id
  categorynames[i] = category.name
end
begin
blogtemp = EltenLink::Blog.posts(elten_link, blog: @searchname, category_id: 0)
rescue EltenLink::Error
  alert(_("Error"))
  $scene = @scene
  return
end
@postname = []
@postid = []
@postmaxid = 0
@postnew=[]
@postcategories=[]
blogtemp.posts.each_with_index do |post, i|
  @postid[i] = post.id
  @postmaxid = post.id if post.id > @postmaxid
  @postname[i] = post.name
    @postnew[i] = post.unread ? 1 : 0
  @postname[i]=p_("Blog", "New")+": "+@postname[i] if @postnew[i]>0
  @postcategories[i]=post.categories.to_a
end
@fields=[]
for i in 0..@postid.size-1
  f=ListBox.new(categorynames,header: @postname[i],index: 0,flags: ListBox::Flags::MultiSelection)
  for c in @postcategories[i]
    ind=categoryids.find_index(c)
    f.selected[ind]=true if ind!=nil
    end
  @fields.push(f)
    end
@fields+=[Button.new(_("Save")),Button.new(_("Cancel"))]
@form=Form.new(@fields)
loop do
  loop_update
  @form.update
  break if key_pressed?(:key_escape) or ((key_pressed?(:key_space) or key_pressed?(:key_enter)) and @form.index==@form.fields.size-1)
  if (key_pressed?(:key_space) or key_pressed?(:key_enter)) and (@form.index==@form.fields.size-2 or key_held?(0x11))
    ou=""
for i in 0..@postid.size-1
  ch=[]
  for j in 0..@form.fields[i].selected.size-1
    ch.push(categoryids[j]) if @form.fields[i].selected[j]==true
  end
  ou+=@postid[i].to_s+":"+ch.join(",")+"|" if ch.size>0
end
begin
  for i in 0..@postid.size-1
    ch=[]
    for j in 0..@form.fields[i].selected.size-1
      ch.push(categoryids[j]) if @form.fields[i].selected[j]==true
    end
    EltenLink::Blog.update_post(elten_link, blog: @searchname, post_id: @postid[i], categories: ch)
  end
rescue EltenLink::Error
  alert(_("Error"))
  else
  alert(p_("Blog", "Recategorized"))
end
speech_wait
break
    end
  end
$scene=@scene
end
end

class Scene_Blog_Post_Move
  def initialize(owner,category,post,categoryselindex=0,postselindex=0, return_scene: nil)
    @return_scene = return_scene
    @owner=owner
    @category=category
    @post=post
    @categoryselindex=categoryselindex
    @postselindex=postselindex
  end
  def main
    @blogids=[]
    @blognames=[]
    begin
    b=EltenLink::Blog.managed(elten_link)
    rescue EltenLink::Error
      alert(_("Error"))
      $scene=Scene_Main.new
      return
      end
            for blog in b
        @blogids.push(blog.id)
        @blognames.push(blog.name)
      end
      @form=Form.new([ListBox.new(@blognames,header: p_("Blog", "Post destination"),index: @blogids.index(@owner)||0), ListBox.new([p_("Blog", "Move this post and all comments"),p_("Blog", "Move only this post, delete all comments"), p_("Blog", "Copy this post and all comments")],header: p_("Blog", "Move type")), Button.new(p_("Blog", "Move")), Button.new(_("Cancel"))])
      loop do
        loop_update
        @form.update
        if @form.fields[2].pressed?
begin
EltenLink::Blog.move_post(elten_link, blog: @owner, post_id: @post, destination: @blogids[@form.fields[0].index], move_type: @form.fields[1].index)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
else
  alert(p_("Blog", "The post has been moved."))
end
speech_wait
break
          end
        break if key_pressed?(:key_escape) or @form.fields[3].pressed?
                  end
    $scene = @return_scene || Scene_Blog_Posts.new(@owner,@category,@categoryselindex,@postselindex)
  end
end

class Scene_Blog_Options
  def initialize(blog=nil, scene=nil)
    blog=Session.name if blog==nil
    @blog=blog
    @domain=""
    begin
      bt=EltenLink::Blog.domain_info(elten_link, blog: @blog)
      @domain=bt.domain
    rescue EltenLink::Error
    end
    @settings=[]
    @scene=scene
  end
  def getconfig
    @values={}
    @languages = {}
    @timezones={}
    begin
      a=EltenLink::Blog.options_get(elten_link, blog: @blog)
      @values=a.options
      @languages = a.languages
      @timezones = a.timezones
    rescue EltenLink::Error
    end
    end
  def currentconfig(key)
    getconfig if @values==nil
    return @values[key]
  end
  def setcurrentconfig(key,val)
@changed=true if @values[key]!=val.to_s
    @values[key]=val.to_s
end
  def setting_category(cat)
    @settings.push([cat, nil])
    @form.fields[0].options.push(cat)
  end
  def on_load(&func)
    return if @settings.size==0
    @settings.last[1]=func
    end
def make_setting(label, type, key, mapping=nil)
  return if @settings.size==0
  mapping=mapping.map{|x|x.to_s} if mapping!=nil
  @settings.last.push([label, type, key, mapping])
end
def save_category
  for i in 2...@settings[@category].size
    setting=@settings[@category][i]
    next if setting==nil || setting[1]==:custom
    index=i-1
    field=@form.fields[index]
    next if field==nil
    val=field.value
    val=val.to_i if setting[1]==:number
    val=val ? 1 : 0 if setting[1]==:bool
    val=setting[3][val] if setting[3]!=nil
    setcurrentconfig(setting[2], val)
    end
  end
def show_category(id)
  return if @form==nil or @settings[id]==nil
  save_category if @category!=nil
  @category=id
  @form.show_all
  @form.fields[1...-3]=[]
  f=[]
for s in @settings[id][2..-1]
  label, type, key, mapping = s
  field=nil
  case type
  when :text
    field=EditBox.new(label, text: currentconfig(key).to_s, quiet: true)
    when :longtext
      field=EditBox.new(label, type: EditBox::Flags::MultiLine, text: currentconfig(key).to_s, quiet: true)
    when :number
    field=EditBox.new(label, type: EditBox::Flags::Numbers, text: currentconfig(key).to_i.to_s, quiet: true)
    when :bool
      field=CheckBox.new(label, checked: currentconfig(key).to_i!=0)
      when :custom
        field=Button.new(label)
        proc=key
        field.on(:press, 0, true, &proc)
    else
      index=currentconfig(key)
      index=mapping.find_index(index)||0 if mapping!=nil
      field=ListBox.new(type, header: label, index: index.to_i)
    end
@form.fields.insert(@form.fields.size-3, field)
end
@settings[id][1].call if @settings[id][1]!=nil
end
def apply_settings
  save_category
  j={}
  for k in @values.keys
    v=@values[k]
    j[k]=v
  end
  begin
    EltenLink::Blog.options_set(elten_link, blog: @blog, options: j)
    @changed=false
  rescue EltenLink::Error => error
    alert(error.wordpress_reason || error.code || _("Error"))
  end
  end
def make_window
  @form=Form.new
  @form.fields[0] = ListBox.new([], header: p_("Blog", "Category"))
  @form.fields[1]=Button.new(_("Apply"))
  @form.fields[2]=Button.new(_("Save"))
  @form.fields[3]=Button.new(_("Cancel"))
end
def load_general
  setting_category(p_("Blog", "General"))
  make_setting(p_("Blog", "Blog name"), :text, "blogname")
  make_setting(p_("Blog", "Blog description"), :text, "blogdescription")
  langs=[]
  langsmapping=[]
  getconfig if @languages==nil
  for lang in @languages.keys
    l=@languages[lang]
    langsmapping.push(lang)
    langs.push(l['english_name']+"("+l['native_name']+")")
  end
  make_setting(p_("Blog", "Language"), langs, 'WPLANG', langsmapping)
  make_setting(p_("Blog", "Mark this blog as public. Blogs that are not marked public request search engines such as Google not to show them in search results (some search engines may not respect this setting)"), :bool, "blog_public")
end
def load_comments
  setting_category(p_("Blog", "Comments"))
  make_setting(p_("Blog", "Comments can be written"), [p_("Blog", "By all visitors"), p_("Blog", "By all visitors, but I must approve each person's first comment"), p_("Blog", "By all visitors, but I must approve every comment"), p_("Blog", "By Elten users only")], "^commentingtype")
  make_setting(p_("Blog", "Automatically approve comments from Elten users"), :bool, "elten_autoapprove_comments")
  make_setting(p_("Blog", "Disable commenting on older posts"), :bool, "close_comments_old_posts")
  make_setting(p_("Blog", "Number of days after which commenting on a post will be disabled"), :number, "close_comments_days_old")
  make_setting(p_("Blog", "Allow threaded comments"), :bool, "thread_comments")
  make_setting(p_("Blog", "Maximum comment thread depth"), :number, "thread_comments_depth")
  make_setting(p_("Blog", "Order comments on the website"), [p_("Blog", "Ascending"), p_("Blog", "Descending")], "order_comments", ["asc", "desc"])
  make_setting(p_("Blog", "Split comments on the website into pages"), :bool, "page_comments")
  make_setting(p_("Blog", "Comments per page"), :number, "comments_per_page")
  make_setting(p_("Blog", "Display first"), [p_("Blog", "Newest comments"), p_("Blog", "Oldest comments")], "default_comments_page", ["newest", "oldest"])
  make_setting(p_("Blog", "Pending comments"), :custom, Proc.new{insert_scene(Scene_Blog_Comments.new(@blog))})
  on_load {
  if currentconfig("comment_registration").to_i==1
    @form.fields[1].index=3
  elsif currentconfig("comment_moderation").to_i==1
    @form.fields[1].index=2
  elsif currentconfig("comment_whitelist").to_i==1
    @form.fields[1].index=1
  end
  @form.fields[1].on(:move) {
  case @form.fields[1].index
  when 0
    setcurrentconfig("comment_whitelist", 0)
    setcurrentconfig("comment_moderation", 0)
    setcurrentconfig("comment_registration", 0)
  when 1
    setcurrentconfig("comment_whitelist", 1)
    setcurrentconfig("comment_moderation", 0)
    setcurrentconfig("comment_registration", 0)
  when 2
    setcurrentconfig("comment_whitelist", 0)
    setcurrentconfig("comment_moderation", 1)
    setcurrentconfig("comment_registration", 0)
  when 3
    setcurrentconfig("comment_whitelist", 0)
    setcurrentconfig("comment_moderation", 0)
    setcurrentconfig("comment_registration", 1)
  end
  }
  @form.fields[3].on(:change) {
  if @form.fields[3].checked
    @form.show(4)
  else
    @form.hide(4)
    end
  }
  @form.fields[3].trigger(:change)
  @form.fields[5].on(:change) {
  if @form.fields[5].checked
    @form.show(6)
  else
    @form.hide(6)
    end
  }
  @form.fields[5].trigger(:change)
  @form.fields[8].on(:change) {
  if @form.fields[8].checked
    @form.show(9)
    @form.show(10)
  else
    @form.hide(9)
    @form.hide(10)
    end
  }
  @form.fields[8].trigger(:change)
  }
end
def load_posts
  setting_category(p_("Blog", "Posts"))
  make_setting(p_("Blog", "Posts displayed per page on the website"), :number, "posts_per_page")
  make_setting(p_("Blog", "Use emoticons"), :bool, "use_smilies")
  links = [p_("Blog", "Simple (https://example.com/?p=123)"), p_("Blog", "Full date and post name (https://example.com/2020/01/01/example-post)"), p_("Blog", "Month and post name (https://example.com/2020/01/example-post)"), p_("Blog", "Just a post id (https://example.com/posts/123/)"), p_("Blog", "Just a post name (https://example.com/example-post/)")]
  linksmapping = ["", "/%year%/%monthnum%/%day%/%postname%/", "/%year%/%monthnum%/%postname%/", "/post/%post_id%", "/%postname%/"]
  if !linksmapping.include?(currentconfig("permalink_structure"))
    linksmapping.push(currentconfig("permalink_structure"))
    links.push(p_("Blog", "Custom"))
  end
  make_setting(p_("Blog", "Link format"), links, "permalink_structure", linksmapping)
    make_setting(p_("Blog", "Posts in RSS"), :number, "posts_per_rss")
  make_setting(p_("Blog", "Use excerpts in RSS"), :bool, "rss_use_excerpt")
end
def load_date
  setting_category(p_("blog", "Date and time"))
  datesmapping = ["j F Y", "Y-m-d", "m/d/Y", "d/m/Y", "F j, Y", "d.m.Y"]
  dates = [p_("Blog", "31 January 2020"), "2020-01-31", "01/31/2020", "31/01/2020", p_("Blog", "January 31, 2020"), "31.01.2020"]
  make_setting(p_("Blog", "Date format"), dates, "date_format", datesmapping)
  timesmapping = ["H:i", "g:i A", "H:i:s", "g:i:s A"]
  times=["14:54", "02:54 PM", "14:54:34", "02:54:34 PM",]
  make_setting(p_("Blog", "Time format"), times, "time_format", timesmapping)
    timezones=[]
  timezonesmapping=[]
  getconfig if @timezones==nil
for k in @timezones.keys
  timezones.push(@timezones[k])
  timezonesmapping.push(k)
end
timezones.push("UTC")
timezonesmapping.push("UTC")
if currentconfig("timezone_string")==""
  timezones.push(p_("Blog", "Custom"))
  timezonesmapping.push("")
end
make_setting(p_("Blog", "Timezone city"), timezones, "timezone_string", timezonesmapping)
days=[p_("Blog", "Sunday"), p_("Blog", "Monday"), p_("Blog", "Tuesday"), p_("Blog", "Wednesday"), p_("Blog", "Thursday"), p_("Blog", "Friday"), p_("Blog", "Saturday")]
make_setting(p_("Blog", "First day of the week"), days, "start_of_week")
end
def load_others
  setting_category(p_("Blog", "Others"))
  if holds_premiumpackage("scribe")
  blogs=get_blogs
  b=[p_("Blog", "Do not set")]
  bm=[""]
    for bl in blogs
    if bl.url!="https://"+@domain+"/"
    b.push(bl.name+" ("+bl.url+")")
    bm.push(bl.url)
    end
  end
  u=currentconfig("blog_redirect")
  if !bm.include?(u)
    b.push(u)
    bm.push(u)
    end
  make_setting(p_("Blog", "If you want to redirect all browsers visiting this blog to another site, select it here"), b, "blog_redirect", bm)
  else
    make_setting(p_("Blog", "If you want to redirect all browsers visiting this blog to another site, select it here"), :custom, Proc.new{requires_premiumpackage("scribe")})
  end
  make_setting(p_("Blog", "My WordPress account"), :custom, Proc.new{insert_scene(Scene_Blog_Profile.new)})
  make_setting(p_("Blog", "Open WordPress admin panel in my browser"), :custom, Proc.new{
begin
bt=EltenLink::Blog.domain_info(elten_link, blog: @blog)
rescue EltenLink::Error => error
      alert(error.wordpress_reason || error.code || _("Error"))
      return $scene=Scene_Main.new
else
  d="https://"+bt.domain+"/wp-admin"
      process_url(d)
  end
  })
  make_setting(p_("Blog", "Manage tags"), :custom, Proc.new{insert_scene(Scene_Blog_Tags.new(@blog))})
  make_setting(p_("Blog", "Manage blog domain"), :custom, Proc.new{
  c=false
  if @changed
    confirm(p_("Blog", "The blog settings have been changed. If you continue with the domain change, your changes will be lost. Do you want to continue anyway? To save the new settings, select No, then select Apply before changing the domain.")) {c=true}
  else
    c=true
    end
  $scene = Scene_Blog_Domain.new(@blog, @scene) if c
  })
  end
  def get_blogs
          begin
          blogtemp = EltenLink::Blog.list(elten_link, owner: Session.name)
          rescue EltenLink::Error
            return []
          end
blogs=[]
for source in blogtemp
  b=Struct_Blog_Blog.new
  b.id=source.id
  b.name=source.name
  b.cnt_posts=source.cnt_posts
  b.cnt_comments=source.cnt_comments
  b.url=source.url
  b.lastpost=source.lastpost
  b.description=source.description
  b.followed=source.followed
  b.lang=source.lang
  blogs.push(b)
end
return blogs
    end
  def main
    @changed=false    
    make_window
        load_general
        load_comments
        load_posts
        load_date
        load_others
        @form.focus
        loop do
          loop_update
          @form.update
          show_category(@form.fields[0].index) if @category!=@form.fields[0].index
          if @form.fields[-3].pressed?
            apply_settings
            speak(_("Saved"))
          end
                    if @form.fields[-2].pressed? or (key_pressed?(:key_enter) and !@form.fields[@form.index].is_a?(Button) and !(@form.fields[@form.index].is_a?(EditBox) && (@form.fields[@form.index].flags&EditBox::Flags::MultiLine)>0))
            apply_settings
            alert(_("Saved"))
            if @scene==nil
            $scene=Scene_Main.new
          else
            $scene=@scene
            end
          end
          if key_pressed?(:key_escape) or @form.fields[-1].pressed?
            if @scene==nil
            $scene=Scene_Main.new
          else
            $scene=@scene
            end
          end
          break if $scene!=self
        end
      end
    end
    
    class Struct_Blog_Blog
      attr_accessor :id, :name, :description, :cnt_posts, :cnt_comments, :url, :lastpost, :followed, :lang, :owners, :elten, :library, :library_user
      def initialize
        @id=""
        @name=""
        @description=""
        @cnt_posts=0
        @cnt_comments=0
        @url=""
        @lastpost=0
        @followed=false
        @lang=""
        @owners=[]
        @elten=false
        @library=false
        @library_user = nil
      end
    end
    
class Struct_Blog_Post
  attr_accessor :owner
  attr_accessor :id
  attr_accessor :name
  attr_accessor :unread
  attr_accessor :audio
  attr_accessor :audio_url
  attr_accessor :excerpt
  attr_accessor :author
  attr_accessor :text
  attr_accessor :date
  attr_accessor :moddate
  attr_accessor :url
  attr_accessor :comments
  attr_accessor :followed
  attr_accessor :mention
  attr_accessor :iseltenuser
  def initialize(id=0)
    @id=id
    @audio=false
    @unread=false
    @name=""
    @owner=Session.name
    @author=""
    @text=""
    @date=0
    @moddate=0
    @iseltenuser=false
    @audio_url=""
    @excerpt=""
    @url=""
    @comments=0
    @followed=nil
  end
end

class Scene_Blog_Tags
  def initialize(owner, scene=nil)
    @owner=owner
    @scene=scene
  end
  def main
    begin
    bt=EltenLink::Blog.tags_list(elten_link, blog: @owner)
    rescue EltenLink::Error
      alert(_("Error"))
      return $scene=Scene_Main.new
    end
    @tags=[]
    for source in bt
      @tags.push(Struct_Blog_Tag.new(source.id))
      @tags.last.name=source.name
    end
    @sel=ListBox.new(@tags.map{|t|t.name}, header: p_("Blog", "Tags"), index: 0, flags: 0, quiet: false)
    @sel.bind_context{|menu|
    menu.option(p_("Blog", "New tag"), nil, "n") {
    tagname = input_text(p_("Blog", "Tag name"), flags: 0, text: "", escapable: true)
    if tagname!=nil
      begin
      tagid=EltenLink::Blog.tag_create(elten_link, blog: @owner, name: tagname)
      rescue EltenLink::Error => error
        alert(error.wordpress_reason || error.code || _("Error"))
      else
        @tags.push(Struct_Blog_Tag.new(tagid.to_i))
        @tags.last.name=tagname
        @sel.options.push(tagname)
        @sel.focus
        end
      end
    }
    if @tags.size>0
    menu.option(p_("Blog", "Delete tag"), nil, :del) {
    begin
    EltenLink::Blog.tag_delete(elten_link, blog: @owner, tag_id: @tags[@sel.index].id)
    rescue EltenLink::Error
      alert(_("error"))
    else
      @tags.delete_at(@sel.index)
      @sel.options.delete_at(@sel.index)
      play_sound("editbox_delete")
      @sel.say_option
      end
    }
    end
    }
    loop do
      loop_update
      @sel.update
      break if key_pressed?(:key_escape)
      end
        if @scene!=nil
      $scene=@scene
    else
      $scene=Scene_Main.new
      end
    end
  end

  class Struct_Blog_Tag
    attr_accessor :id, :name
    def initialize(id=0)
      @id=id
      @name=""
    end
    end
  
class Scene_Blog_PostEditor
  def initialize(owner,post=0,category=0,categoryselindex=0,postselindex=0, return_scene: nil)
    @return_scene = return_scene
  @owner=owner
  @post=post
  @category = category
@categoryselindex = categoryselindex
@postselindex = postselindex
  end
  def show_publish_error(message, error)
    code = error.respond_to?(:code) ? error.code.to_s : ""
    details = error.message.to_s.strip
    details = error.class.to_s if details == ""
    details += " (#{code})" if code != "" && !details.include?(code)
    wordpress_reason = error.wordpress_reason if error.is_a?(EltenLink::Error)
    diagnostic = [wordpress_reason, details].compact.join(" - ")
    trace = Array(error.backtrace).first(8).join("\n")
    Log.warning("Blog publishing failed: #{error.class}: #{diagnostic}\n#{trace}")
    alert(message % { error: wordpress_reason || details })
  rescue StandardError => display_error
    Log.warning("Blog publishing error reporting failed: #{display_error.class}: #{display_error.message}")
    alert(_("Error"))
  end
  def main
    resetdate=false
    audio_draft_key=Digest::SHA256.hexdigest("#{@owner.to_s.downcase}:#{@post.to_i}")[0, 24]
    audio_directory=Dirs.temp
    if @post==0
      begin
        account_key=Digest::SHA256.hexdigest(Session.name.to_s.downcase)
        audio_directory=EltenPath.join(Dirs.eltendata, "drafts", account_key, "blog_post_audio")
        FileUtils.mkdir_p(audio_directory)
      rescue StandardError => error
        Log.warning("Cannot prepare persistent blog audio draft directory: #{error.class}: #{error.message}")
        audio_directory=Dirs.temp
      end
    end
    audio_draft_path=EltenPath.join(audio_directory, "audioblogpost-#{audio_draft_key}.opus")
    begin
    bt = EltenLink::Blog.categories(elten_link, blog: @owner)
    rescue EltenLink::Error => error
      show_publish_error(p_("Blog", "The post editor could not load categories. Details: %{error}"), error)
      speech_wait
      return $scene=Scene_Main.new
    end
    @categories = []
    for source in bt.categories
      c=Struct_Blog_Category.new
      c.id=source.id
      c.name=source.name
      @categories.push(c)
    end
        begin
        bt = EltenLink::Blog.tags_list(elten_link, blog: @owner)
    rescue EltenLink::Error => error
      show_publish_error(p_("Blog", "The post editor could not load tags. Details: %{error}"), error)
      speech_wait
      return $scene=Scene_Main.new
    end
    @tags= []
    for source in bt
      t=Struct_Blog_Tag.new
      t.id=source.id
      t.name=source.name
      @tags.push(t)
    end
    @fields = [
edt_title = EditBox.new(p_("Blog", "Post title"),text: "",quiet: true),
lst_editor = ListBox.new([p_("Blog", "Rich-text editor"), p_("Blog", "Source editor (HTML and WordPress shortcodes)")], header: p_("Blog", "Editor")),
edt_post = EditBox.new(p_("Blog", "Post"), type: EditBox::Flags::MultiLine|EditBox::Flags::HTML|EditBox::Flags::Formattable,text: "",quiet: true),
btn_audio = OpusRecordButton.new(p_("Blog", "Audio content"), audio_draft_path, max_bitrate: 128),
lst_categories = ListBox.new(@categories.map{|c|c.name},header: p_("Blog", "Post categories"),index: 0,flags: ListBox::Flags::MultiSelection),
lst_tags = ListBox.new(@tags.map{ |t| t.name}, header: p_("Blog", "Post tags"), index: 0, flags: ListBox::Flags::MultiSelection),
lst_visibility = ListBox.new([p_("Blog", "Show to everyone"),p_("Blog", "Show to Elten users only")],header: p_("Blog", "Visibility")),
edt_excerpt = EditBox.new(p_("Blog", "Excerpt"), type: EditBox::Flags::MultiLine,text: "",quiet: true),
chk_schedule = CheckBox.new(p_("Blog", "Schedule this post to be published in the future")),
btn_scheduledate = DateButton.new(p_("Blog", "Publication date"), (Time.now.year..(Time.now.year+3)), include_hour: true),
chk_comments = CheckBox.new(p_("Blog", "Allow users to comment on this post"), checked: true),
btn_send = Button.new(p_("Blog", "Send")),
btn_cancel = Button.new(_("Cancel"))
]
lst_tags.bind_context{|menu|
menu.option(p_("Blog", "Add tag to this post"), nil, "n") {
tagname=input_text(p_("Blog", "Tag to add"), flags: 0, text: "", escapable: true)
if tagname!=nil
tagname=tagname.strip
if tagname==""
  alert(p_("Blog", "Enter a tag name."))
else
tagindex=-1
for i in 0...@tags.size
  if @tags[i].name.downcase==tagname.downcase
    tagindex=i
    break
    end
end
if tagindex==-1 and confirm(p_("Blog", "This tag does not exist. Do you want to create it now?"))
  tagid=-1
  begin
    tagid=EltenLink::Blog.tag_create(elten_link, blog: @owner, name: tagname).to_i
    alert(p_("Blog", "The tag could not be created because the server returned an invalid identifier.")) if tagid<=0
  rescue EltenLink::Error => error
    show_publish_error(p_("Blog", "The tag could not be created. Details: %{error}"), error)
  end
  if tagid>0
    @tags.push(Struct_Blog_Tag.new(tagid))
    @tags.last.name=tagname
    lst_tags.options.push(tagname)
    tagindex=@tags.size-1
    end
  end
if tagindex>=0
  lst_tags.select_multiselection_indices([tagindex])
  lst_tags.index=tagindex
  lst_tags.focus
  end
end
end
}
}
for i in 0...@categories.size
  lst_categories.selected[i] = true if @categories[i].id == @category
end
if @post>0
  begin
  bt=EltenLink::Blog.post_details(elten_link, blog: @owner, post_id: @post)
  rescue EltenLink::Error => error
    show_publish_error(p_("Blog", "The post could not be loaded for editing. Details: %{error}"), error)
      speech_wait
      return $scene=Scene_Main.new
    end
    title=bt.title
    privacy=bt.private ? 1 : 0
    comments=bt.comments ? 1 : 0
        cats=bt.categories
    tags=bt.tags
    time=bt.date
    if time.to_i>Time.now.to_i+60
      resetdate=true
      chk_schedule.checked=true
      tim=Time.at(time.to_i)
      btn_scheduledate.setdate(tim.year, tim.month, tim.day, tim.hour, tim.min, tim.sec)
      end
    post=bt.content.to_s
excerpt=bt.excerpt.to_s
       post.gsub!(/\[audio[^\]]*src\=(([^\" ]+)|(\"[^\"]+\"))[^\]]*\]\[\/audio\]/) {
ph=$1
ph[0..0]="" if ph[0..0]=="\""
ph.chop! if ph[-1..-1]=="\""
ph = EltenLink::Client.absolute_api_url(ph)
    btn_audio.set_source(ph, changed: false, needs_upload: false)
    ""
    }
    edt_title.set_text(title)
    edt_post.set_text(post)
    edt_excerpt.set_text(excerpt)
    chk_comments.checked=comments
    lst_visibility.index=privacy
    for i in 0...@categories.size
      lst_categories.selected[i]=(cats.include?(@categories[i].id))
    end
    for i in 0...@tags.size
      lst_tags.selected[i] = (tags.include?(@tags[i].id))
    end
    end
    if @post == 0
      @draft = Draft.new(@owner.to_s.downcase, config_key: "BlogPostsDrafts", collection: "blog_post_drafts",
        empty: proc { |data| %w[text title excerpt].all? { |field| data[field].to_s == "" } && data["audio"] != true })
      data = @draft.restore({ "text" => "" }, editor: true)
      edt_title.set_text(data.fetch("title", ""))
      edt_excerpt.set_text(data.fetch("excerpt", ""))
      lst_editor.index = data["editor"] == 1 ? 1 : 0
      edt_post.flags = EditBox::Flags::MultiLine if lst_editor.index == 1
      edt_post.set_text(data["text"])
      lst_visibility.index = data["private"] == true ? 1 : 0
      chk_comments.checked = data.fetch("comments", true) == true
      chk_schedule.checked = data["schedule"] == true && holds_premiumpackage("scribe")
      date = data["date"]
      btn_scheduledate.setdate(*date) if date.is_a?(Array) && date.size == 6 && date[0].to_i > 0
      if data["categories"].is_a?(Array)
        @categories.each_with_index { |category, index| lst_categories.selected[index] = data["categories"].include?(category.id) }
      end
      if data["tags"].is_a?(Array)
        @tags.each_with_index { |tag, index| lst_tags.selected[index] = data["tags"].include?(tag.id) }
      end
      if data["audio"] == true
        if File.file?(audio_draft_path)
          btn_audio.set_source(audio_draft_path)
        else
          alert(p_("Blog", "The audio saved with this draft is no longer available on this device."))
        end
      end
    end
    @lasteditor=lst_editor.index
    lst_editor.on(:move) {
if @lasteditor==0
  text=edt_post.text_html
else
  text=edt_post.text
end
flags=EditBox::Flags::MultiLine
if lst_editor.index==0
  flags|=EditBox::Flags::HTML|EditBox::Flags::Formattable
  end
    edt_post.flags=flags
    edt_post.set_text(text)
    @lasteditor=lst_editor.index
    }
@form = Form.new(@fields, quiet: @draft != nil)
if @draft
  @draft.bind(@form, edt_post) {
    { "title" => edt_title.text, "text" => lst_editor.index == 0 ? edt_post.text_html : edt_post.text,
      "editor" => lst_editor.index, "excerpt" => edt_excerpt.text,
      "categories" => @categories.each_with_index.select { |_, index| lst_categories.selected[index] }.map { |category, _| category.id },
      "tags" => @tags.each_with_index.select { |_, index| lst_tags.selected[index] }.map { |tag, _| tag.id },
      "private" => lst_visibility.index == 1, "comments" => chk_comments.checked, "schedule" => chk_schedule.checked,
      "audio" => btn_audio.source == audio_draft_path && File.file?(audio_draft_path),
      "date" => [btn_scheduledate.year, btn_scheduledate.month, btn_scheduledate.day, btn_scheduledate.hour, btn_scheduledate.min, btn_scheduledate.sec] }
  }
  @form.focus
end
@form.hide(btn_scheduledate) if !chk_schedule.checked
chk_schedule.on(:change) {
chk_schedule.checked = false if chk_schedule.checked && !requires_premiumpackage("scribe")
if chk_schedule.checked
  @form.show(btn_scheduledate)
else
 @form.hide(btn_scheduledate) 
end
}
editor_state = proc {
  {
    "title" => edt_title.text,
    "text" => lst_editor.index == 0 ? edt_post.text_html : edt_post.text,
    "editor" => lst_editor.index,
    "excerpt" => edt_excerpt.text,
    "categories" => @categories.each_with_index.select { |_, index| lst_categories.selected[index] }.map { |category, _| category.id },
    "tags" => @tags.each_with_index.select { |_, index| lst_tags.selected[index] }.map { |tag, _| tag.id },
    "private" => lst_visibility.index,
    "comments" => chk_comments.checked,
    "schedule" => chk_schedule.checked,
    "date" => [btn_scheduledate.year, btn_scheduledate.month, btn_scheduledate.day, btn_scheduledate.hour, btn_scheduledate.min, btn_scheduledate.sec],
    "audio_source" => btn_audio.source,
    "audio_changed" => btn_audio.source_changed?
  }
}
original_editor_state = editor_state.call
loop do
  loop_update
  #if btn_audio.empty?
    #@form.show(lst_editor)
    #@form.show(edt_post)
  #else
    #@form.hide(lst_editor)
    #@form.hide(edt_post)
    #end
  @form.update
  if key_pressed?(:key_escape) or btn_cancel.pressed?
    if @draft ? @draft.close(detach: false) : (editor_state.call == original_editor_state || confirm(p_("Blog", "Are you sure you want to cancel creating this post?")))
      if @draft && @draft.last_close_action == :saved
        alert(p_("Blog", "The draft has been saved. To continue editing it, open the new post editor for this blog again."))
        break
      end
      break if btn_audio.delete_audio==true
  end
  end
  if btn_send.pressed? || (key_held?(0x11) && key_pressed?(:key_enter))
    scheduled_at = nil
    suc=true
    if chk_schedule.checked
      if btn_scheduledate.year==0
        alert(p_("Blog", "Publication date not set"))
        suc=false
        @form.index=btn_scheduledate
        btn_scheduledate.focus
      else
        scheduled_at = Time.local(btn_scheduledate.year, btn_scheduledate.month, btn_scheduledate.day,
                                  btn_scheduledate.hour, btn_scheduledate.min, btn_scheduledate.sec)
        if scheduled_at.to_i <= Time.now.to_i
          alert(p_("Blog", "The selected publication date is in the past"))
          suc=false
        end
      end
    end
    case lst_editor.index
    when 0
      text = edt_post.text_html
      when 1
        text = edt_post.text
        end
cats=[]
for i in 0...@categories.size
  cats.push(@categories[i].id) if lst_categories.selected[i]==true
end
tagids = []
for i in 0...@tags.size
  tagids.push(@tags[i].id) if lst_tags.selected[i] == true
end
if suc
  date_value = scheduled_at&.to_i
  date_value = Time.now.to_i if resetdate && scheduled_at.nil?
  excerpt = nil
  excerpt = edt_excerpt.text if edt_excerpt.text!="" || @post>0
  audio_url = btn_audio.uploaded_source
  audio_source = btn_audio.source
  if audio_source != nil && audio_url == nil && btn_audio.source_needs_upload?
    begin
      audio=btn_audio.get_recording_file(true)
      raise IOError, "Audio encoder did not return a file" if audio==nil
      invalid_audio=false
      File.open(audio, "rb") do |file|
        if file.read(4)!="OggS"
          invalid_audio=true
        end
      end
      if invalid_audio
        alert(p_("Blog", "The selected audio file is not a valid Ogg Opus file."))
        @draft&.autosave
        @form.index=btn_audio
        btn_audio.focus
        next
      end
      client = elten_link
      audio_url = Tasks.run(title: p_("Blog", "Uploading audio. Press Escape to cancel."), show_after: 0, cancellable: true) do |_progress, cancellation_token|
        File.open(audio, "rb") do |file|
          EltenLink::Blog.upload_audio(client, blog: @owner, data: file, cancellation_token: cancellation_token)
        end
      end
      if audio_url.to_s == ""
        alert(p_("Blog", "The server did not return an address for the uploaded audio."))
        @draft&.autosave
        @form.index=btn_audio
        btn_audio.focus
        next
      end
      btn_audio.mark_uploaded_source(audio_url)
    rescue Tasks::Cancelled
      alert(p_("Blog", "Audio upload cancelled. The recording is still available in the editor."))
      @draft&.autosave
      @form.index=btn_audio
      btn_audio.focus
      next
    rescue EltenLink::Error => error
      show_publish_error(p_("Blog", "The audio could not be uploaded. Details: %{error}"), error)
      @draft&.autosave
      @form.index=btn_audio
      btn_audio.focus
      next
    rescue StandardError => error
      show_publish_error(p_("Blog", "The audio could not be prepared. Details: %{error}"), error)
      @draft&.autosave
      @form.index=btn_audio
      btn_audio.focus
      next
    end
  elsif audio_source != nil && audio_url == nil
    audio_url = audio_source
  end
  content = nil
  text_changed = @post==0 ? text.to_s!="" : text!=original_editor_state["text"]
  if text_changed || btn_audio.source_changed?
    audio_content = audio_url == nil ? nil : %Q([audio src="#{audio_url}"][/audio])
    content = [text.to_s, audio_content].reject { |part| part.to_s.strip == "" }.join("\n\n")
  end
  begin
    if @post>0
      EltenLink::Blog.update_post(elten_link, blog: @owner, post_id: @post, title: edt_title.text, content: content, excerpt: excerpt, categories: cats, tags: tagids, private: lst_visibility.index, comments: chk_comments.checked, date: date_value)
    else
      EltenLink::Blog.create_post(elten_link, blog: @owner, title: edt_title.text, content: content, excerpt: excerpt, categories: cats, tags: tagids, private: lst_visibility.index, comments: chk_comments.checked, date: date_value)
    end
  rescue EltenLink::Error => error
    show_publish_error(p_("Blog", "The post could not be published. Details: %{error}"), error)
    @draft&.autosave
    next
  rescue StandardError => error
    show_publish_error(p_("Blog", "The post could not be published. Details: %{error}"), error)
    @draft&.autosave
    next
  end
        draft_deleted = @draft == nil || @draft.sent(show_error: false)
        alert(publication_message(scheduled_at, draft_deleted: draft_deleted))
        btn_audio.delete_audio(true)
        break
      end
      end
  end
    $scene = @return_scene || Scene_Blog_Posts.new(@owner,@category,@categoryselindex,@postselindex)
  ensure
    @draft&.detach
  end

  private

  def publication_message(scheduled_at, draft_deleted:)
    if scheduled_at
      message = if draft_deleted
                  p_("Blog", "Post scheduled for %{date} at %{time}.")
                else
                  p_("Blog", "Post scheduled for %{date} at %{time}. The saved draft could not be deleted. If it appears again, discard it to avoid a duplicate.")
                end
      message % { date: format_localized_date(scheduled_at, include_weekday: false), time: scheduled_at.strftime("%H:%M:%S") }
    elsif draft_deleted
      p_("Blog", "The post has been published.")
    else
      p_("Blog", "The post has been published, but its saved draft could not be deleted. If the old draft appears again, discard it instead of publishing it a second time.")
    end
  end
end
  
  class Struct_Blog_Category
    attr_accessor :id
   attr_accessor :posts
   attr_accessor :url
   attr_accessor :name
   attr_accessor :parent
   def initialize
     @id=0
     @name=""
     @parent=0
     @url=""
     @posts=0
   end
 end
 
 class Scene_Blog_Comments
  def initialize(blog=nil, status="hold", scene=nil)
    @blog=blog
    @blog=Session.name if blog==nil
    @status=status
    @scene=scene
  end
  def main
    @comments=[]
    @sel = TableBox.new([nil, p_("Blog", "Post"), p_("Blog", "Comment")], [], index: 0, header: p_("Blog", "Comments"))
    @sel.bind_context{|menu|context(menu)}
    refresh
    @sel.focus
    loop do
      loop_update
      @sel.update
      break if key_pressed?(:key_escape)
    end
    if @scene==nil
    $scene=Scene_Main.new
  else
    $scene=@scene
    end
  end
  def context(menu)
    if @comments.size>0
            menu.option(p_("Blog", "Approve"), nil, "r") {
      assign(@comments[@sel.index], "approve")
      }
      if @status!="spam"
      menu.option(p_("Blog", "Assign as spam"), nil, "m") {
      assign(@comments[@sel.index], "spam")
      }
      end
      menu.option(p_("Blog", "Delete"), nil, :del) {
      confirm(p_("Blog", "Are you sure you want to delete this comment?")) {
      deletecomment(@comments[@sel.index])
      }
      }
    end
    menu.submenu(p_("Blog", "Show")) {|m|
    if @status!="hold"
    m.option(p_("Blog", "Pending comments")) {
    @status="hold"
    refresh
    @sel.focus
    }
  end
  if @status!="spam"
    m.option(p_("Blog", "Comments assigned as spam")) {
    @status="spam"
    refresh
    @sel.focus
    }
    end
    }
    end
    def assign(comment, status)
      begin
      EltenLink::Blog.comment_assign(elten_link, blog: @blog, comment_id: comment.id, status: status)
      rescue EltenLink::Error => error
        alert(error.wordpress_reason || error.code || _("Error"))
      end
    refresh
    @sel.say_option
  end
      def deletecomment(comment)
      begin
      EltenLink::Blog.comment_delete(elten_link, blog: @blog, comment_id: comment.id)
      rescue EltenLink::Error => error
        alert(p_("Blog", "Could not delete the comment: %{error}") % { error: error.message })
        return
      end
    refresh
    play_sound("editbox_delete")
    @sel.say_option
    end
    def refresh
      begin
            ct=EltenLink::Blog.comments_list(elten_link, blog: @blog, status: @status)
      rescue EltenLink::Error
        alert(_("Error"))
        return
      end
        @comments.clear
        for source in ct
            @comments.push(Struct_Blog_Comment.new)
            @comments.last.id=source.id
              @comments.last.author=source.author
                @comments.last.postname=source.postname
                  @comments.last.content=source.content
            end
            @sel.rows=nil
            r=[]
            for c in @comments
              r.push([c.author, c.postname, c.content])
            end
            @sel.rows=r
            @sel.reload
      end
    end
    
    class Struct_Blog_Comment
      attr_accessor :id, :postname, :author, :content
      def initialize
        @id=0
        @postname=""
        @author=""
        @content=""
        end
      end
      
      class Scene_Blog_Followers
        def initialize(owner=Session.name,scene=nil)
    @owner=owner
    @scene=scene
    end
def main
begin
if @owner!=nil
  b=EltenLink::Blog.followers(elten_link, blog: @owner)
else
  b=EltenLink::Blog.new_followers(elten_link)
  end
rescue EltenLink::Error
  alert(_("Error"))
  $scene=@scene
  $scene = Scene_Main.new if $scene==nil
  return
end
  users=[]
  blogs=[]
  blognames=[]
  for source in b
    blogs.push(source.blog)
    blognames.push(source.blog_name)
    users.push(source.user)
    end
  if users.size==0
    alert(@owner==nil ? p_("Blog", "No new followers.") : p_("Blog", "This blog is not followed by any user"))
  else
    rows=[]
    for i in 0...b.size
      rows.push([users[i], blognames[i]])
    end
    head=p_("Blog", "Followers")
    head="" if @owner==nil
        @sel=TableBox.new([nil, p_("Blog", "Blog")], rows, index: 0, header: head, quiet: false)
        @sel.bind_context{|menu|
        if blogs.size>0
          menu.useroption(users[@sel.index])
          menu.option(p_("Blog", "Open blog")) {insert_scene(Scene_Blog_Main.new(blogs[@sel.index], 0, Scene_Main.new))}
          end
        }
    loop do
      loop_update
      @sel.update
      usermenu(users[@sel.index]) if key_pressed?(:key_enter) and users.size>0
            break if key_pressed?(:key_escape) or key_pressed?(:key_left) or $scene!=self
      end
    end
$scene=@scene    
    $scene = Scene_Main.new if $scene==nil
end
end

class Struct_Blog_Mention
  attr_accessor :id, :blog, :postid, :author, :message, :time
end

class Scene_Blog_Domain
  def initialize(blog=nil, scene=nil)
    blog=Session.name if blog==nil
    @blog=blog
    @scene=scene
  end
  
  def main
    begin
    bt=EltenLink::Blog.domain_info(elten_link, blog: @blog)
    rescue EltenLink::Error => error
      alert(error.wordpress_reason || error.code || _("Error"))
      return $scene=Scene_Main.new
    end
    @trname=bt.suggested
    @form=Form.new ([
    @txt_olddomain = EditBox.new(p_("Blog", "Current blog domain"), type: EditBox::Flags::ReadOnly, text: bt.domain, quiet: true),
    @btn_change = Button.new(p_("Blog", "Change")),
    nil, nil, nil,nil,nil,
    @btn_cancel = Button.new(_("Cancel"))
    ])
    @btn_change.on(:press) {changer}
    @done=false
    loop do
      loop_update
      @form.update
      break if key_pressed?(:key_escape) or @btn_cancel.pressed? or @done
      end
    if @scene==nil
  $scene=Scene_Main.new
else
  $scene=@scene
end
  end
  def changer
    @lst_domaintype = @form.fields[2] = ListBox.new([
    p_("Blog", "Personal Elten blog domain (%{username}.elten.blog)")%{:username=>Session.name},
    p_("Blog", "Shared Elten blog domain (selectedname.s.elten.blog)"),
    p_("Blog", "External domain")
    ], header: p_("Blog", "Domain type"))
    @txt_domaininstructions = @form.fields[3] = EditBox.new(p_("Blog", "Buying your own domain"), type: EditBox::Flags::ReadOnly, text: p_("Blog", "To continue, you should point your domain to Elten Blogging server.\nYou can buy your own domain from domain providers, such as ovh.com, domain.com, godaddy.com or bluehost.com."), quiet: true)
        @edt_domain = @form.fields[4] = EditBox.new("", type: 0, text: "", quiet: true)
    @txt_fulldomain = @form.fields[5] = EditBox.new(p_("Blog", "Final new blog address"), type: EditBox::Flags::ReadOnly, text: "", quiet: true)
    @btn_next = @form.fields[6] = Button.new(p_("Blog", "Proceed with domain change"))
    @edt_domain.on(:change) {
    case @lst_domaintype.index
    when 0
      @txt_fulldomain.set_text((@trname+".elten.blog").downcase)
      when 1
        @txt_fulldomain.set_text((@edt_domain.text+".s.elten.blog").downcase)
        when 2
          @txt_fulldomain.set_text((@edt_domain.text).downcase)
    end
}
    @lst_domaintype.on(:move) {
    @lst_domaintype.index = 0 if @lst_domaintype.index == 2 && !requires_premiumpackage("scribe")
    case @lst_domaintype.index
    when 0
      @form.hide(@edt_domain)
      @form.hide(@txt_domaininstructions)
      when 1
        @form.show(@edt_domain)
        @form.hide(@txt_domaininstructions)
        @edt_domain.header= p_("Blog", "Domain prefix (prefix.s.elten.blog)")
        when 2
          @form.show(@edt_domain)
          @form.show(@txt_domaininstructions)
          @edt_domain.header= p_("Blog", "Domain (like example.com)")
        end
        @edt_domain.trigger(:change)
    }
    @lst_domaintype.trigger(:move)
    @btn_next.on(:press) {@done=changeproceed}
    @form.hide(@btn_change)
    @form.index=@lst_domaintype
    @form.focus
  end
  def changevalidate
    return false if @lst_domaintype.index == 2 && !requires_premiumpackage("scribe")
    if @txt_fulldomain.text==@txt_olddomain.text
      alert(p_("Blog", "The new domain is the same as a previous one"))
      return false
    end
    if @lst_domaintype.index==0 && EltenLink::Blog.exists?(elten_link, blog: Session.name)
      alert(p_("Blog", "You already have one blog associated with your Elten profile. Please change its type and then proceed."))
      return false
    end
    if @lst_domaintype.index==1 && @edt_domain.text.include?(".")
      alert(p_("Blog", "Only first-level subdomains are allowed"))
      return false
    end
    if @lst_domaintype.index==1 && @edt_domain.text.size<3
      alert(p_("Blog", "The blog subdomain must be at least 3 characters long"))
      return false
      end
    dom=@txt_fulldomain.text
    if (/[^a-z0-9\.\-]/=~dom)!=nil
      alert(p_("Blog", "The entered domain contains invalid characters"))
      return false
      end
    if dom[0..0]=="." || dom[0..0]=="-" || dom.include?("-.") || dom.include?(".-") || dom[-1..-1]=="." || dom[-1..-1]=="-" || !dom.include?(".") || dom.split(".").last.size<2 || dom=="elten.blog"
      alert(p_("Blog", "The entered domain is not valid"))
      return false
      end
    end
  def changeproceed
    return false if changevalidate==false
    return false if !confirm(p_("Blog", "Warning! If you change your blog URL, some links may stop working. Direct links to posts or other resources on your blog will no longer work at their previous URLs. You will need to update them manually. Are you sure you want to continue?"))
    dom=@txt_fulldomain.text
    d=".elten.blog"
    if dom[-1*d.size..-1]!=d
if externalchangecheck(dom)==false
    @form.focus
    return false
  end
end
begin
EltenLink::Blog.domain_change(elten_link, blog: @blog, domain: dom)
rescue EltenLink::Error => error
  alert(error.wordpress_reason || error.code || _("Error"))
  return false
else
  alert(p_("Blog", "Blog domain changed"))
  return true
  end
    end
    def externalchangecheck(domain)
      begin
      dt=EltenLink::Blog.domain_proper_targets(elten_link)
      rescue EltenLink::Error
        return false
      end
        host=dt.host
      ip=dt.ip
      text=p_("Blog", "Configure your domain to point to the Elten Blogging server using the details below. If you have any problems, ask for help on the forum.

Where possible, we recommend using a CNAME record because it does not need to be updated if the IP address of the server hosting your blog changes, for example during an Elten Blogging server migration. Point the CNAME record to %{host}.

Many domain registrars do not support CNAME records for apex domains. In that case, use an A record and point it to the following IP address:
%{ip}

Pointing a domain is not the same as configuring an alias or an HTTP 301/3xx redirect; aliases and HTTP redirects will not work.

Detailed instructions are available from your domain provider, for example at:
https://support.us.ovhcloud.com/hc/en-us/articles/115001994890-Getting-Familiar-with-DNS

Once you have finished, continue.")%{:ip=>ip,:host=>host}
      form=Form.new([
      txt=EditBox.new(p_("Blog", "Setting the domain"), type: EditBox::Flags::MultiLine|EditBox::Flags::ReadOnly, text: text, quiet: true),
      btn_next = Button.new(p_("Blog", "Done, continue")),
      btn_cancel = Button.new(_("Cancel"))
      ])
      r=true
      btn_cancel.on(:press) {
      r=false
      form.resume
      }
      form.cancel_button = btn_cancel
      btn_next.on(:press) {
      begin
      ch=EltenLink::Blog.domain_check(elten_link, domain: domain)
      rescue EltenLink::Error
        alert(_("Error"))
        next
      end
      if ch.status==0
        alert(p_("Blog", "Your domain does not point to Elten Blogs. Try again, or wait for the DNS changes to propagate. Full DNS propagation may take up to 24 hours."))
      elsif ch.status==1
        alert(p_("Blog", "Your domain points to Elten Blogs, but the www subdomain does not. Please fix it."))
      else
        return true
        end
      }
      form.wait
      return r
      end
  end
