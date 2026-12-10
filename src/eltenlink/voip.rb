# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. 
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details. 
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>. 

require "base64"
require "fiddle"
require "json"
require "openssl"
require "socket"
require "thread"
require "zlib"

require_relative "../eapi/conferencenative"
require_relative "voip_udp"

module EltenLink

class VoIP

CommandAliases = {'update'=>1}
ResponseAliases={'success'=>0,'error'=>1}
CommandTimeout = 5.0
CommandReadChunk = 16 * 1024
ConferenceHost = "conferencing.elten.link"
SendTimeLimit = 1024
PingLimit = 128
PingTimeout = 30
ChannelSecretLimit = 16
CrcLogInterval = 5.0
CrcLogBurstLimit = 8

class CommandTimeoutError < StandardError; end

class MessageType
Audio=1
Text=2
Whisper=3
Noop=200
Reemit=201
Ping=251
Pong=252
end

attr_reader :connected, :latency, :uid, :tcp_requested, :streams, :multi_session
def initialize
@closing=false
@tcp_requested=false
@reconnecting=false
@reconnect_thread = nil
@last_uuid=nil
@last_password=nil
@latency=0
@sendtimes={}
@receivetimes={}
@sendbytes=0
@receivedbytes=0
@cur_rx_packets=0
@cur_lostpackets=0
@starttime=Time.now.to_f
@key = OpenSSL::PKey::RSA.new(2048)
@tcp=nil
@udp=nil
@udp_transport=nil
@uid=nil
@secret=nil
@chid=0
@connected=false
@cipher_mutex=Mutex.new
@cipher=OpenSSL::Cipher::AES256.new :CTR
@channel_secrets={}
@received={}
@receive_mutex=Mutex.new
@timing_mutex=Mutex.new
@crc_log_mutex=Mutex.new
@crc_log_window_started=nil
@crc_log_last_failure=nil
@crc_log_reported=0
@crc_log_suppressed=0
@pings={}
@tcp_mutex = Mutex.new
@update_mutex = Mutex.new
@receive_hooks=[]
@params_hooks=[]
@status_hooks=[]
@ping_hooks=[]
@params_queue=Queue.new
@params_queue_mutex=Mutex.new
@params_stop=Object.new
@params_stop_enqueued=false
@params_thread=Thread.new do
Thread.current.report_on_exception=false
loop do
params=@params_queue.pop
break if params.equal?(@params_stop)
@params_hooks.dup.each do |hook|
begin
hook.call(params)
rescue Exception => e
log(2, "VoIP params hook: #{e.class}: #{e.message} #{Array(e.backtrace).join("\n")}")
end
end
end
end
@mutes=[]
@chat_mutes=[]
@streams_mutes=[]
@streamid_mutes=[]
@streams=[]
@bigpackets=false
end
def connect(username, token)
@closing=false
@username=username
@token=token
@mutes=[@username]
@bigpackets=false
tcp=TCPSocket.new(ConferenceHost,8133)
ctx = EltenAPI::TLS.client_context
@tcp = OpenSSL::SSL::SSLSocket.new(tcp, ctx)
@tcp.sync_close=true
@tcp.hostname = ConferenceHost if @tcp.respond_to?(:hostname=)
begin
@tcp.connect_nonblock
rescue IO::WaitReadable, OpenSSL::SSL::SSLErrorWaitReadable
if IO.select([@tcp], nil, nil, 2)
retry
else
raise CommandTimeoutError, "TLS connection timed out"
end
rescue IO::WaitWritable, OpenSSL::SSL::SSLErrorWaitWritable
if IO.select(nil, [@tcp], nil, 2)
retry
  else
raise CommandTimeoutError, "TLS connection timed out"
end
end
@tcp.post_connection_check(ConferenceHost)
encodings = ['deflate', 'zstd']
encodings.push('xz') if defined?(XZ_AVAILABLE) && XZ_AVAILABLE
command("session_encodings", {'encodings'=>encodings}, reconnect: false)
command("session_aliasversion", {'version'=>1}, reconnect: false)
resp=command("login", {'login'=>username, 'token'=>token, 'publickey'=>Base64.strict_encode64(@key.public_key.to_der), 'udp_p2p_v1'=>true, 'multi_session_v1'=>true}, reconnect: false)
if resp!=false
configure_login(resp)
stop_transport_thread(@tcpthread)
@tcpthread=Thread.new {
until @closing
if @tcp_requested==false
sleep(0.5)
else
sleep(0.1)
end
update
end
}
connect_udp
@connected=true
else
return false
end
return true
rescue Exception
begin
@tcp.close if @tcp!=nil && !@tcp.closed?
rescue Exception
end
@tcp=nil
begin
tcp.close if tcp!=nil && !tcp.closed?
rescue Exception
end
return false
end
def configure_login(response)
  secret = Base64.strict_decode64(response.fetch('secret'))
  if response.key?('udp_p2p_v1')
    registration = response['udp_p2p_v1']
    raise IOError, "Invalid UDP negotiation" unless registration.is_a?(Hash)
    transport = UDPTransport.new(self, registration, ConferenceHost, 8133)
  elsif secret.bytesize != 256
    raise IOError, "Missing legacy UDP secret"
  end
  @uid = response.fetch('id')
  @secret = secret
  @udp_transport = transport
  @multi_session = response['multi_session_v1'] == true
  @session_mutes = @multi_session ? {@uid => [true, false, true]} : {}
  @mutes = @multi_session ? [] : [@username]
end
private :configure_login

def create_channel(params)
st=command("create", params)
if st!=false
@last_uuid=nil if @last_group_call
@last_group_call=nil
@last_password = params['password']
log(-1, "Conference: created channel of id #{st['id']}")
return st
else
return false
end
end
def message_group_call(group_id, call_id=nil)
params={'group_id'=>group_id}
params['call_id']=call_id unless call_id.nil?
generation=@update_mutex.synchronize do
  return false if @reconnecting && @reconnect_thread!=Thread.current
  response=command("message_group_call", params, return_error: true)
  return nil if !response || response['status']=='retry'
  return false unless response['status']=='success' && response['channel'].to_i>0 && !response['channel_uuid'].to_s.empty?
  joined=response['call_id']
  return false unless joined.is_a?(String) && !joined.empty? && (call_id.nil? || call_id==joined)
  @last_group_call=[group_id, joined]
  @last_uuid=response['channel_uuid']
  @last_password=nil
  joined
end
update
generation
end
def edit_channel(id, params)
prm=params.dup
st=command("edit", prm)
log(-1, "Conference: edited channel of id #{id}")
return st
end
def join_channel(id, password=nil, uuid=nil)
log(-1, "Conference: joining channel #{id}") if id!=nil
log(-1, "Conference: joining channel #{uuid}") if id==nil and uuid!=nil
r=command("join", {'channel'=>id, 'password'=>password, 'uuid'=>uuid})
st=r!=false && r['status']=='success'
if st==true
@last_uuid=uuid if @last_group_call
@last_group_call=nil
@last_password=password
update
log(-1, "Conference: joined channel #{id}")
else
log(-1, "Conference: failed to join channel #{id}")
end
return st
end
def leave_channel
log(-1, "Conference: leaving channel")
r=command("leave", {}, reconnect: false)
if r!=false
@last_uuid=nil
@last_group_call=nil
update
end
return r!=false && r['status']=='success'
end
def list_channels
cmd=command('list', {}, notify_failure: false)
if cmd==false
thread=@reconnect_thread
thread.join(CommandTimeout+3) if thread!=nil && thread.alive?
cmd=command('list') if @connected && !@reconnecting
end
return {} if cmd==false
return cmd['channels']
end
def update
@update_mutex.synchronize {
send(200, "")
requested_at=Process.clock_gettime(Process::CLOCK_MONOTONIC)
resp=command("update", @udp_transport ? @udp_transport.update_params : {})
if resp.is_a?(Hash) && resp['updated']
log(-1, "Conference: updating parameters")
@chid=resp['channel']
@stamp=resp['channel_stamp']
@last_uuid = resp['channel_uuid']
if (channel=resp.dig('params', 'channel')).is_a?(Hash) && channel['message_group_id'] && channel['call_id']
@last_group_call=[channel['message_group_id'], channel['call_id']]
elsif @chid.to_i==0 || channel.is_a?(Hash)
@last_group_call=nil
end
@cur_rx_packets=0
@cur_lostpackets=0
@timing_mutex.synchronize do
@index=1
@sendtimes.clear
@receivetimes.clear
end
if resp['channel_secret']!=nil
secret=Base64.strict_decode64(resp['channel_secret'])
@cipher_mutex.synchronize do
@channel_secrets.delete(@stamp)
@channel_secrets[@stamp]=secret
@channel_secrets.shift while @channel_secrets.size>ChannelSecretLimit
end
end
@receive_mutex.synchronize { @received={} }
if resp['params']!=nil
if @session_mutes && (members = resp['params'].dig('channel', 'users'))
  live = members.map { |u| u['id'] }
  @session_mutes.delete_if { |id, _| id != @uid && !live.include?(id) }
end
queue_params(resp['params'])
end
end
@udp_transport.configure(resp['udp'], requested_at) if @udp_transport && resp.is_a?(Hash)
if resp.is_a?(Hash) && resp['packets'].is_a?(Array)
for data in resp['packets'].map{|pc|Base64.decode64(pc)}
if @udp_transport
@udp_transport.receive(data)
else
receive(data)
end
end
end
}
end
def queue_params(params)
@params_queue_mutex.synchronize do
return false if @params_stop_enqueued
@params_queue.clear
@params_queue << params
end
true
end
private :queue_params
def close_transport
udpthread=@udpthread
tcpthread=@tcpthread
@udpthread=nil
@tcpthread=nil
tcp=@tcp
udp=@udp
@cipher_mutex.synchronize {
@tcp_mutex.synchronize {
@tcp=nil
@udp=nil
}
}
begin
tcp.close if tcp!=nil && !tcp.closed?
rescue Exception
end
begin
udp.close if udp!=nil && udp.respond_to?(:close) && !udp.closed?
rescue Exception
end
stop_transport_thread(udpthread)
stop_transport_thread(tcpthread)
flush_crc_failure_log
@udp_transport=nil
@connected=false
end
def stop_transport_thread(thread)
return if thread==nil || thread==Thread.current
thread.exit
thread.join
end
private :stop_transport_thread
def log_crc_failure(userid, index, type)
now=Process.clock_gettime(Process::CLOCK_MONOTONIC)
messages=[]
@crc_log_mutex.synchronize do
if @crc_log_last_failure==nil || now-@crc_log_last_failure>=CrcLogInterval
messages << crc_log_summary if @crc_log_suppressed>0
@crc_log_reported=0
@crc_log_suppressed=0
@crc_log_window_started=now
elsif now-@crc_log_window_started>=CrcLogInterval
messages << crc_log_summary if @crc_log_suppressed>0
@crc_log_suppressed=0
@crc_log_window_started=now
end
@crc_log_last_failure=now
if @crc_log_reported<CrcLogBurstLimit
@crc_log_reported+=1
messages << "VoIP: Wrong CRC signature for packet #{index} from #{userid}, type #{type}"
else
@crc_log_suppressed+=1
end
end
messages.each{|message|log(-1, message)}
end
private :log_crc_failure
def flush_crc_failure_log
message=nil
@crc_log_mutex.synchronize do
message=crc_log_summary if @crc_log_suppressed>0
@crc_log_window_started=nil
@crc_log_last_failure=nil
@crc_log_reported=0
@crc_log_suppressed=0
end
log(-1, message) if message!=nil
end
private :flush_crc_failure_log
def crc_log_summary
"VoIP: suppressed #{@crc_log_suppressed} additional wrong CRC packet logs within a #{CrcLogInterval}-second window"
end
private :crc_log_summary
def disconnect(graceful: true)
log(0, "Conference: disconnecting from server")
@closing=true
tcp=@tcp
executecommand("close") if graceful && tcp!=nil && !(tcp.closed? rescue true)
close_transport
end
def request_close
send_close=@last_group_call && @connected && !@closing
@closing=true
executecommand("close", deadline: command_deadline(0.5)) if send_close
@receive_hooks.clear
@params_hooks.clear
@status_hooks.clear
@ping_hooks.clear
@params_queue_mutex.synchronize do
if !@params_stop_enqueued
@params_stop_enqueued=true
@params_queue.clear
@params_queue << @params_stop
end
end
[@tcp, @udp].each do |socket|
begin
socket.close if socket!=nil && socket.respond_to?(:close) && !socket.closed?
rescue Exception
end
end
true
end
def free
request_close
if @reconnect_thread!=nil
stop_transport_thread(@reconnect_thread)
@reconnect_thread=nil
end
if @params_thread!=nil
@params_thread.join if @params_thread!=Thread.current
@params_thread=nil
end
disconnect
end
def reconnect
@reconnecting=true
log(0, "Conference: reconnecting with uid #{@last_uuid.to_s}")
username, token = @username, @token
uuid, password, group_call = @update_mutex.synchronize { [@last_uuid, @last_password, @last_group_call] }
mutes=@mutes.dup
chat_mutes=@chat_mutes.dup
streams_mutes=@streams_mutes.dup
streamid_mutes=@streamid_mutes.dup
disconnect(graceful: group_call.nil?)
sleep(1)
loop do
  unless connect(username, token)
    sleep(1)
    next
  end
  set_packet_method(:tcp) if @tcp_requested==true
  update
  if group_call
    if message_group_call(*group_call).nil?
      disconnect(graceful: false)
      sleep(1)
      next
    end
  elsif uuid!=nil
    join_channel(nil, password, uuid)
  end
  break
end
@reconnecting=false
update
mutes.each { |name| mute(name) unless name.casecmp?(@username) }
chat_mutes.each { |name| chat_mute(name) }
streams_mutes.each { |name| streams_mute(name) unless name.casecmp?(@username) }
unless @own_account_audio_mute.nil?
  @own_account_audio_mute ? mute(@username) : unmute(@username)
end
unless @own_account_streams_mute.nil?
  @own_account_streams_mute ? streams_mute(@username) : streams_unmute(@username)
end
streamid_mutes.each{|m|streamid_mute(m)}
for i in 0...@streams.size
s=@streams[i]
if s!=nil
@streams[i][:id]=command("stream_add", {'name'=>s[:name], 'channels'=>s[:channels], 'x'=>s[:x], 'y'=>s[:y]})['id']||0
end
end
update
rescue Exception
@reconnecting=false
log(2, "VoIP reconnect: #{$!.to_s} #{$@.to_s}")
end
def generate_packet(type, message, p1=0, p2=0, p3=0, p4=0, userid=nil, index=nil, ignore_stamp=false)
return nil if @chid==0 && type<200
return nil if (message=="" && type<10) || !message.is_a?(String)
message=message+""
return nil if type<200 && @cipher_mutex.synchronize { @channel_secrets[@stamp]==nil }
crc=Zlib.crc32(message)
if userid==nil
userid=@uid
end
@timing_mutex.synchronize do
if index==nil
index=@index
@index+=1
end
if type==1 && userid==@uid
send_index=index&0xffff
@sendtimes.delete(send_index)
@sendtimes[send_index]=Time.now.to_f
@sendtimes.shift while @sendtimes.size>SendTimeLimit
end
end
bytes=[userid%256, userid/256, @stamp%256, (@stamp/256)%256, @stamp/256/256, index%256, index/256, type, p1, p2, p3, p4, crc%256, (crc/256)%256, (crc/256/256)%256, crc/256/256/256]
data=bytes.pack("C*")
@cipher_mutex.synchronize {
if message!=""
if ignore_stamp==false && (@stamp!=0 && @channel_secrets[@stamp]!=nil && @channel_secrets[@stamp].bytesize!=0)
key=@channel_secrets[@stamp]
if @cipher.key_len!=key.bytesize
case key.bytesize
when 16
@cipher=OpenSSL::Cipher::AES128.new :CTR
when 24
@cipher=OpenSSL::Cipher::AES192.new :CTR
when 32
@cipher=OpenSSL::Cipher::AES256.new :CTR
end
end
@cipher.encrypt
@cipher.key=key
@cipher.iv=data
data+=@cipher.update(message.b).b+@cipher.final.b
else
data+=message.b
end
end
}
return data
end
def send(type, message, p1=0, p2=0, p3=0, p4=0, userid=nil, index=nil, ignore_stamp=false)
data = generate_packet(type, message, p1, p2, p3, p4, userid, index, ignore_stamp)
send_packet(data)
return true
rescue Exception
return false
end
def send_packet(data)
return false if data==nil
return @udp_transport.send(data) if @udp_transport
@sendbytes+=data.bytesize
if !@tcp_requested
@udp.send(data, 0, ConferenceHost, 8133)
else
command("packet", {'packet'=>Base64.encode64(data)})
end
return true
rescue Exception
log(2, "Voip send: #{$!.to_s} #{$@.to_s}s")
return false
end
def send_coll(coll)
if coll.size==1
send_packet(coll[0])
elsif coll.size>1
cx=coll.map{|c|[c.bytesize].pack("I")+c}.join
send(255, cx, coll.size, 0, 0, 0, nil, nil, true)
end
end
def send_multi(packets)
return if !packets.is_a?(Array)
coll=[]
for pc in packets
if pc.size>2
m=generate_packet(pc[0], pc[1], pc[2]||0, pc[3]||0, pc[4]||0, pc[5]||0, pc[6]||nil, pc[7]||nil, pc[8]||false)
if m!=nil
if 16+coll.map{|c|c.bytesize+4}.sum+4+m.bytesize>[(($udpmaxpacketsize||1400)-(@udp_transport ? @udp_transport.reserve : 0)), 256].max || coll.size>16
send_coll(coll)
coll.clear
end
coll.push(m)
end
end
end
send_coll(coll) if coll.size>0
rescue Exception
log(2, "Voip send_multi: #{$!.to_s} #{$@.to_s}")
end
def on_params(&block)
@params_hooks.push(block) if block!=nil
end
def on_receive(&block)
@receive_hooks.push(block) if block!=nil
end
def on_status(&block)
@status_hooks.push(block) if block!=nil
end
def on_ping(&block)
@ping_hooks.push(block) if block!=nil
end
def mute(user)
@own_account_audio_mute = true if user.casecmp?(@username)
log(-1, "Conference: muting user #{user}")
@mutes.push(user) if !@mutes.include?(user)
command("mute", {'user'=>user})
end
def unmute(user)
@own_account_audio_mute = false if user.casecmp?(@username)
log(-1, "Conference: unmuting user #{user}")
command("unmute", {'user'=>user})
@mutes.delete(user)
end
def chat_mute(user)
log(-1, "Conference: muting chat of user #{user}")
@chat_mutes.push(user) if !@chat_mutes.include?(user)
command("chat_mute", {'user'=>user})
end
def chat_unmute(user)
log(-1, "Conference: unmuting chat of user #{user}")
command("chat_unmute", {'user'=>user})
@chat_mutes.delete(user)
end
def streams_mute(user)
@own_account_streams_mute = true if user.casecmp?(@username)
log(-1, "Conference: muting streams of user #{user}")
@streams_mutes.push(user) if !@streams_mutes.include?(user)
command("streams_mute", {'user'=>user})
end
def streams_unmute(user)
@own_account_streams_mute = false if user.casecmp?(@username)
log(-1, "Conference: unmuting streams of user #{user}")
command("streams_unmute", {'user'=>user})
@streams_mutes.delete(user)
end
def streamid_mute(id)
log(-1, "Conference: muting stream #{id}")
@streamid_mutes.push(id) if !@streamid_mutes.include?(id)
command("streamid_mute", {'stream'=>id})
end
def streamid_unmute(id)
log(-1, "Conference: unmuting stream #{id}")
command("streamid_unmute", {'stream'=>id})
@streamid_mutes.delete(id)
end
def kick(userid)
log(-1, "Conference: kicking user #{userid}")
command("kick", {'userid'=>userid})
end
def accept(userid)
log(-1, "Conference: accepting user #{userid}")
command("accept", {'userid'=>userid})
end
def ban(username)
log(-1, "Conference: banning user #{username}")
command("ban", {'username'=>username})
end
def unban(username)
log(-1, "Conference: unbanning user #{username}")
command("unban", {'username'=>username})
end
def admin(username)
log(-1, "Conference: granting administration to user #{username}")
command("admin", {'username'=>username})
end
def unadmin(username)
log(-1, "Conference: denying administration to user #{username}")
command("unadmin", {'username'=>username})
end
def whitelist(username)
log(-1, "Conference: adding user #{username} to channel whitelist")
command("whitelist", {'username'=>username})
end
def whiteunlist(username)
log(-1, "Conference: removing user #{username} from channel whitelist")
command("whiteunlist", {'username'=>username})
end
def supervise(userid)
log(-1, "Conference: supervising user #{userid}")
command("supervise", {'userid'=>userid})
end
def unsupervise(userid)
log(-1, "Conference: unsupervising user #{userid}")
command("unsupervise", {'userid'=>userid})
end
def follow(channel)
log(-1, "Conference: following channel #{channel}")
command("follow", {'channel'=>channel})
end
def unfollow(channel)
log(-1, "Conference: unfollowing channel #{channel}")
command("unfollow", {'channel'=>channel})
end
def speech_request
log(-1, "Conference: requesting speech")
command("speech_request", {})
end
def speech_refrain
log(-1, "Conference: refraining speech")
command("speech_refrain", {})
end
def speech_allow(userid, replace=false)
log(-1, "Conference: allowing speech to user #{userid}")
command("speech_allow", {'userid'=>userid, 'replace'=>replace})
end
def speech_deny(userid)
log(-1, "Conference: denying speech to user #{userid}")
command("speech_deny", {'userid'=>userid})
end
def public_key(userid)
c=command("publickey", {'userid'=>userid})
return nil if c==false
return nil if c['publickey']==nil || c['publickey']==""
return OpenSSL::PKey::RSA.new(Base64.strict_decode64(c['publickey']))
rescue Exception
log("Conference: public_key error: #{$!.to_s}")
return nil
end
def object_add(resid, name, x, y)
return command("object_add", {'resid'=>resid, 'name'=>name, 'x'=>x, 'y'=>y})['id']
end
def object_remove(id)
command("object_remove", {'id'=>id})
end
def stream_add(name, channels, x, y)
id=command("stream_add", {'name'=>name, 'channels'=>channels, 'x'=>x, 'y'=>y})['id']||0
@streams.push({id: id, name: name, channels: channels, x: x, y: y})
log(-1, "VoIP: registering stream of id #{id} for #{@streams.size-1}")
return @streams.size-1
rescue Exception
return nil
end
def stream_remove(id)
log(-1, "VoIP: unregistering stream of id #{id} for #{stream_id(id)}")
command("stream_remove", {'id'=>stream_id(id)})
@streams[id]=nil
end

def ping(material="")
now=Time.now
r,t=@timing_mutex.synchronize do
@pings.delete_if{|_id, sent_at| now-sent_at>PingTimeout}
@pings.shift while @pings.size>=PingLimit
id=0
id=rand(16777216) while @pings.key?(id) || id==0
@pings[id]=now
[id, now.sec*1000+now.usec/1000]
end
message=[r].pack("I")
message<<material if material!=""
send(251, message, t%256, t/256)
end
def pong(message)
t=Time.now.sec*1000+Time.now.usec/1000
send(252, message, t%256, t/256)
end
def diceroll(t=6)
log(-1, "Conference: rolling #{t}-sided dice")
send(101, "", t, 0)
end
def key
@key
end
def set_packet_method(method)
case method
when :tcp
command("packet_method", {'method'=>'tcp'})
@tcp_requested=true
log(-1, "VOIP: setting packet method to TCP")
when :udp
command("packet_method", {'method'=>'udp'})
@tcp_requested=false
log(-1, "VOIP: setting packet method to UDP")
end
end
def stream_id(n)
s=@streams[n]
if s!=nil
return s[:id]
else
return 0
end
end
def p2p_status
transport=@udp_transport
transport && transport.status
end

def p2p_allowed?
return true unless defined?(::EltenAPI::Configuration) && ::EltenAPI::Configuration.respond_to?(:allowp2p)
::EltenAPI::Configuration.allowp2p != false
end
private
def udp_port
@udp.addr[1]
end
def send_udp_packet(data, endpoint)
return false unless @udp && !@udp.closed?
sent=@udp.sendmsg_nonblock(data, 0, Socket.sockaddr_in(endpoint[1], endpoint[0]), exception: false)
@sendbytes+=data.bytesize if sent==data.bytesize
sent==data.bytesize
rescue IOError, SystemCallError, SocketError
false
end
def send_relay_packet(data)
if @udp_transport.server_ready? && data.bytesize<=($udpmaxpacketsize||1400)
return true if send_udp_packet(data, @udp_transport.server)
end
@sendbytes+=data.bytesize
command("packet", {'packet'=>Base64.strict_encode64(data)})!=false
end
def set_session_mutes(id, audio, chat, streams)
  return false unless @multi_session
  result = command("session_mutes", {"userid"=>id, "audio"=>audio, "chat"=>chat, "streams"=>streams})
  return false unless result.is_a?(Hash)
  @session_mutes[id] = [audio, chat, streams]
  true
end

def use_for_legacy_listeners
  @multi_session && command("legacy_primary").is_a?(Hash)
end

public :set_session_mutes, :use_for_legacy_listeners

def packet_muted?(username, type, streamid, userid=nil)
session_mutes = (@session_mutes || {})[userid] || []
case type
when 1
session_mutes[0] || @mutes.include?(username)
when 2, 101, 111, 112, 113, 114
session_mutes[1] || @chat_mutes.include?(username)
when 21
session_mutes[2] || @streams_mutes.include?(username) || @streamid_mutes.include?(streamid)
else
false
end
end
def connect_udp
log(0, "Conference: connecting to server")
stop_transport_thread(@udpthread)
@udp=UDPSocket.new()
@udp.setsockopt(Socket::SOL_SOCKET, Socket::SO_RCVBUF, 16777216)
@udp.setsockopt(Socket::SOL_SOCKET, Socket::SO_SNDBUF, 16777216)
@udp.bind("0.0.0.0", 0)
if @udp_transport
@udp_transport.tick
else
@sendbytes+=@secret.bytesize
@udp.send(@secret, 0, ConferenceHost, 8133)
end
lasttime = Time.now.to_f
@udpthread = Thread.new {
until @closing
begin
@udp_transport.tick if @udp_transport
data, addr = @udp.recvfrom_nonblock(32768+1024)
@receivedbytes+=data.bytesize
if @udp_transport
lasttime=Time.now.to_f if @udp_transport.receive(data, [addr[3], addr[1]])==:server
else
lasttime=Time.now.to_f
receive(data)
end
rescue IO::EWOULDBLOCKWaitReadable
@reconnect_thread = Thread.new{reconnect} if !@closing && @reconnecting==false && (Time.now.to_f-lasttime>15 && @tcp_requested==false && !@udp_transport)
IO.select([@udp], nil, nil, 0.1)
retry
rescue IO::EWOULDBLOCKWaitWritable
@reconnect_thread = Thread.new{reconnect} if !@closing && @reconnecting==false && (Time.now.to_f-lasttime>15 && @tcp_requested==false && !@udp_transport)
IO.select(nil, [@udp], nil, 0.1)
retry
rescue Exception
@reconnect_thread = Thread.new{reconnect} if !@closing && @reconnecting==false && (Time.now.to_f-lasttime>15 && @tcp_requested==false && !@udp_transport)
log(2, "VoIP UDP: "+$!.to_s+" "+$@.to_s) if !@closing
end
end
}
end
def extract(data)
userid=data.getbyte(0)+data.getbyte(1)*256
stamp=data.getbyte(2)+data.getbyte(3)*256+data.getbyte(4)*256**2
index=data.getbyte(5)+data.getbyte(6)*256
type=data.getbyte(7)
return [userid, stamp, index, type]
end
def receive(data)
receiveTime=Time.now
data=(data+"").b
return if data.bytesize<16
userid, stamp, index, type = extract(data)
return if type<200 && @chid==0
@receive_mutex.synchronize {
@received[userid]||={}
@cur_rx_packets+=1
if index>10
cr=index-((@received[userid][type]||[]).max||0)-1
@cur_lostpackets+=cr if cr>0 && cr<5
end
@received[userid][type]||=[]
return if type<200 && (userid!=0 && (@received[userid][type]||[]).include?(index))
@received[userid][type].push(index) if userid!=0
}
message = ""
crc=data.getbyte(12)+data.getbyte(13)*256+data.getbyte(14)*256**2+data.getbyte(15)*256**3
p1=data.getbyte(8)
p2=data.getbyte(9)
p3=data.getbyte(10)
p4=data.getbyte(11)
if data.bytesize>16
@cipher_mutex.synchronize {
key=@channel_secrets[stamp]||@channel_secrets[@stamp]
if stamp!=0 && key!=nil && key.bytesize!=0
if @cipher.key_len!=key.bytesize
case key.bytesize
when 16
@cipher=OpenSSL::Cipher::AES128.new :CTR
when 24
@cipher=OpenSSL::Cipher::AES192.new :CTR
when 32
@cipher=OpenSSL::Cipher::AES256.new :CTR
end
end
@cipher.decrypt
@cipher.iv=data.byteslice(0...16)
@cipher.key=key
message=@cipher.update(data.byteslice(16..-1)).b+@cipher.final.b
else
message=data.byteslice(16..-1).b
end
}
end
if userid==@uid && type==1
@timing_mutex.synchronize do
@receivetimes[index]=Time.now.to_f
if @receivetimes.size>50
sent=0
received=0
count=0
for ind in @receivetimes.keys
if @sendtimes[ind]!=nil
received+=@receivetimes[ind]
sent+=@sendtimes[ind]
count+=1
end
end
@latency=(received-sent)/count.to_f if count>0
@receivetimes.clear
@sendtimes.clear
end
end
end
if Time.now.to_f-(@statustime||0)>5
@status_hooks.each{|h| h.call(@latency, @sendbytes, @receivedbytes, @cur_lostpackets, @cur_rx_packets, Time.now.to_f-@starttime)}
@statustime=Time.now.to_f
end
if type<200
if Zlib.crc32(message)==crc || crc==0
@receive_hooks.each{|h|h.call(userid, type, message, p1, p2, p3, p4, index)}
else
log_crc_failure(userid, index, type)
end
else
case type
when 251
pong(message)
when 252
return if message.bytesize<4
m=message.unpack("I").first
lt=@timing_mutex.synchronize { @pings.delete(m) }
if lt!=nil
rt=receiveTime
t=rt-lt
@ping_hooks.each{|h|h.call(t.to_f)}
end
@bigpackets=true if message.bytesize>1500
play_sound("signal")
end
end
rescue Exception
log(2, "VoIP Receive: "+$!.to_s+" "+$@.to_s)
end
def command_payload(cmd, params={})
json={':command'=>cmd}
if CommandAliases[cmd].is_a?(Numeric)
json[':c']=CommandAliases[cmd]
json.delete(":command")
end
for k in params.keys
json[k]=params[k]
end
for k in json.keys
if json[k].is_a?(String)
json[k]=json[k]+""
json[k].force_encoding("UTF-8")
end
end
txt=JSON.generate(json)
if txt.bytesize>64 && txt.bytesize<128
z=Zlib::Deflate.deflate(txt.b)
return (+"d".b) << z.bytesize.to_s(36).b << "\n".b << z
elsif txt.bytesize>=128
z=Zstd.compress(txt.b)
return (+"z".b) << Base62.encode(z.bytesize).b << "\n".b << z
elsif txt.bytesize>=128 && defined?(XZ_AVAILABLE) && XZ_AVAILABLE
z=XZ.compress(txt.b)
return (+"x".b) << Base62.encode(z.bytesize).b << "\n".b << z
else
return (+"".b) << txt.b << "\n".b
end
end
def command_deadline(timeout=CommandTimeout)
Time.now.to_f+timeout.to_f
end
def tcp_wait(readable, deadline)
remaining=deadline-Time.now.to_f
raise CommandTimeoutError, "timeout" if remaining<=0
ready=readable ? IO.select([@tcp], nil, nil, remaining) : IO.select(nil, [@tcp], nil, remaining)
raise CommandTimeoutError, "timeout" if ready==nil
true
end
def tcp_read_nonblock(max, deadline)
loop {
begin
data=@tcp.read_nonblock(max)
raise EOFError if data==nil || data.bytesize==0
return data
rescue IO::WaitReadable
tcp_wait(true, deadline)
rescue IO::WaitWritable
tcp_wait(false, deadline)
end
}
end
def tcp_readline(deadline)
buf=+"".b
until buf.end_with?("\n")
buf << tcp_read_nonblock(1, deadline)
end
buf
end
def tcp_read_exact(size, deadline)
size=size.to_i
buf=+"".b
while buf.bytesize<size
buf << tcp_read_nonblock([CommandReadChunk, size-buf.bytesize].min, deadline)
end
buf
end
def tcp_write_all(data, deadline)
data=data.to_s.b
offset=0
while offset<data.bytesize
begin
written=@tcp.write_nonblock(data.byteslice(offset, data.bytesize-offset))
raise IOError, "socket write returned zero bytes" if written==nil || written<=0
offset+=written
rescue IO::WaitReadable
tcp_wait(true, deadline)
rescue IO::WaitWritable
tcp_wait(false, deadline)
end
end
true
end
def executecommand(cmd, params={}, deadline: nil)
return true if @tcp==false || @tcp==nil
begin
s=command_payload(cmd, params)
deadline ||= command_deadline
@tcp_mutex.synchronize {
tcp_write_all(s, deadline)
@sendbytes+=s.bytesize
}
return false
rescue Exception
log(2, "VoIP command write: #{$!.to_s}")
return true
end
end
def handle_command_failure(reconnect, notify: true)
return if @closing
if reconnect
play_sound("right") if notify
if @reconnecting==false && (@reconnect_thread==nil || !@reconnect_thread.alive?)
@reconnect_thread = Thread.new{reconnect()}
end
else
log(0, "Conference: closing broken command connection")
@closing=true
close_transport
end
end
def decode_command_response(ans, deadline)
if ans!=nil && ans.getbyte(0)=="d".getbyte(0)
ns=ans
size=ns.byteslice(1...-1).to_i(36)
a=tcp_read_exact(size, deadline)
@receivedbytes+=size
return Zlib::Inflate.inflate(a)
elsif ans!=nil && ans.getbyte(0)=="x".getbyte(0)
ns=ans
size=Base62.decode(ns.byteslice(1...-1))
a=tcp_read_exact(size, deadline)
@receivedbytes+=size
if defined?(XZ_AVAILABLE) && XZ_AVAILABLE
return XZ.decompress(a)
else
raise "XZ encoding received but XZ is unavailable"
end
elsif ans!=nil && ans.getbyte(0)=="z".getbyte(0)
ns=ans
size=Base62.decode(ns.byteslice(1...-1))
a=tcp_read_exact(size, deadline)
@receivedbytes+=size
return Zstd.decompress(a)
end
ans
end
def command(cmd, params={}, reconnect: true, notify_failure: true, return_error: false)
@cmd_mutex||=Mutex.new
begin
json=nil
@cmd_mutex.synchronize {
deadline=command_deadline
raise IOError, "not connected" if @tcp==false || @tcp==nil
raise IOError, "command write failed" if executecommand(cmd, params, deadline: deadline)
ans=tcp_readline(deadline)
@receivedbytes+=ans.bytesize
ans=decode_command_response(ans, deadline)
json=JSON.load(ans)
}
json['status'] = ResponseAliases.key(json[':s']) if json.is_a?(Hash) && json[':s'].is_a?(Numeric) && ResponseAliases.key(json[':s']).is_a?(String)
return false if json['status']!='success' && !return_error
return json
rescue Exception
log(2, "VoIP command #{cmd}: #{$!.to_s}")
handle_command_failure(reconnect, notify: notify_failure)
return false
end
end
end
end

