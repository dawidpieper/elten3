# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2024 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3.
# Elten is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.
# You should have received a copy of the GNU General Public License along with Elten. If not, see <https://www.gnu.org/licenses/>.

import globalPluginHandler
import ui
import api
from logHandler import log
is_python_3_or_above = (lambda x: [x for x in [False]] and None or x)(True)
import threading
import ctypes
from ctypes import wintypes
import time
import os
import globalCommands
import tones
import json
import speech
import braille
try:
	from braille.buffers import BrailleBuffer
except ImportError:
	from braille import BrailleBuffer
import appModuleHandler
import queueHandler
import buildVersion
import re

kernel32 = ctypes.WinDLL("kernel32")
kernel32.OpenThread.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
kernel32.OpenThread.restype = wintypes.HANDLE
kernel32.CancelSynchronousIo.argtypes = (wintypes.HANDLE,)
kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
kernel32.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
	wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
kernel32.CreateFileW.restype = wintypes.HANDLE
kernel32.ReadFile.argtypes = (wintypes.HANDLE, wintypes.LPVOID, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), wintypes.LPVOID)
kernel32.SetFileInformationByHandle.argtypes = (wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD)
THREAD_TERMINATE = 0x0001
GENERIC_READ = 0x80000000
DELETE = 0x10000
FILE_SHARE_READ_DELETE = 5
OPEN_EXISTING = 3
FILE_DISPOSITION_INFO = 4

LAYERS = frozenset(("speech", "braille", "gestures", "typingecho"))
layers = frozenset()
speech_session = object()
connectionStatuses = ["connected", "layers"]
if is_python_3_or_above:
	connectionStatuses.append("cbckindexing")
if callable(getattr(speech, "isSpeaking", None)):
	connectionStatuses.append("isspeaking")

stopThreads=False
eltenindex=None
eltenindexid=None

if is_python_3_or_above:
	class EltenIndexCallback(speech.commands.BaseCallbackCommand):
		def __init__(self, index, indid=None):
			self.index = index
			self.indid=indid
			self.session = speech_session
		def run(self):
			global eltenindex
			global eltenindexid
			global eltenqueue
			if "speech" not in layers or self.session is not speech_session:
				return
			eltenindex=self.index
			eltenindexid=self.indid
			eltenqueue['indexes'].append({'index':self.index, 'indid':self.indid})
		def __repr__(self):
			return "EltenIndexCallback({index}, {indid})".format(
				index=self.index,indid=self.indid)

	class EltenEmptyCallback(speech.commands.BaseCallbackCommand):
		def run(self): pass
		def __repr__(self): return "EltenEmptyCallback()"

eltenmod=None
eltenbraille = BrailleBuffer(braille.handler)
eltenbrailletext=""

def new_queue():
	return {'gestures': [], 'indexes': [], 'statuses': [], 'returns': []}

eltenqueue = new_queue()
pipe_file = os.path.join(os.getenv("temp"), "elten", "nvda.pipe")


def read_pipe_id():
	with open(pipe_file, "r") as announcement:
		return announcement.read()


def discard_pipe_id(pipeid):
	# Mark the file we checked for deletion, even if Elten has since published another one.
	handle = kernel32.CreateFileW(pipe_file, GENERIC_READ | DELETE, FILE_SHARE_READ_DELETE, None, OPEN_EXISTING, 0, None)
	if handle == wintypes.HANDLE(-1).value:
		return False
	try:
		expected = pipeid.encode("ascii")
		data = ctypes.create_string_buffer(len(expected) + 1)
		size = wintypes.DWORD()
		if not kernel32.ReadFile(handle, data, len(data), ctypes.byref(size), None):
			return False
		if data.raw[:size.value] != expected:
			return True
		delete = ctypes.c_ubyte(1)
		return bool(kernel32.SetFileInformationByHandle(handle, FILE_DISPOSITION_INFO, ctypes.byref(delete), ctypes.sizeof(delete)))
	finally:
		kernel32.CloseHandle(handle)


def join_pipe_thread(worker):
	while worker.is_alive():
		thread_id = getattr(worker, "native_id", worker.ident)
		handle = kernel32.OpenThread(THREAD_TERMINATE, False, thread_id)
		if handle:
			try:
				if worker.is_alive():
					kernel32.CancelSynchronousIo(handle)
			finally:
				kernel32.CloseHandle(handle)
		# A read or write can start just after the cancellation request.
		worker.join(0.05)


def set_layers(names):
	global layers, speech_session, eltenindex, eltenindexid, eltenbrailletext
	previous = layers
	layers = LAYERS.intersection(names) if eltenmod is not None else frozenset()
	removed = previous - layers
	if "speech" in removed:
		speech_session = object()
		eltenindex = eltenindexid = None
		eltenqueue["indexes"] = []
	if "gestures" in removed:
		eltenqueue["gestures"] = []
	if "braille" not in layers:
		handler = braille.handler
		if handler is not None and handler.buffer is eltenbraille:
			handler.buffer = handler.mainBuffer
			queueHandler.queueFunction(queueHandler.eventQueue, handler.update)
	if "braille" in removed:
		eltenbraille.clear()
		eltenbrailletext = ""


class GlobalPlugin(globalPluginHandler.GlobalPlugin):

	__gestures = dict.fromkeys(("kb(laptop):NVDA+A", "kb(laptop):NVDA+L",
		"kb(desktop):NVDA+downArrow", "kb(desktop):NVDA+upArrow"), "eltengesture")

	def getScript(self, gesture):
		if "gestures" in layers and getattr(api.getFocusObject(), "appModule", None) is eltenmod:
			return super(GlobalPlugin, self).getScript(gesture)

	def script_eltengesture(self, gesture):
		if "gestures" in layers and getattr(api.getFocusObject(), "appModule", None) is eltenmod:
			eltenqueue["gestures"].extend(gesture.identifiers)

	def event_typedCharacter(self, obj, nextHandler, ch):
		if "typingecho" not in layers or obj.appModule is not eltenmod:
			return nextHandler()
		speakTyped = speech.speakTypedCharacters
		speech.speakTypedCharacters = lambda ch: None
		try:
			return nextHandler()
		finally:
			speech.speakTypedCharacters = speakTyped

	def elten_close_pipes(self):
		global eltenqueue, eltenmod
		self.queue_stop.set()
		if self.queue_thread is not None:
			join_pipe_thread(self.queue_thread)
			self.queue_thread = None
		pipes = (self.input_pipe, self.output_pipe, self.status_pipe)
		self.input_pipe = self.output_pipe = self.status_pipe = None
		eltenmod = None
		eltenqueue = new_queue()
		try:
			set_layers(())
		finally:
			for pipe in pipes:
				if pipe is not None:
					try:
						pipe.close()
					except Exception:
						log.exception("Elten: closing pipe")

		if self.pipe_id:
			discard_pipe_id(self.pipe_id)
			self.pipe_id = None

	def elten_open_pipes(self, pipeid):
		name = "\\\\.\\pipe\\" + pipeid
		for attempt in range(3):
			if stopThreads or read_pipe_id() != pipeid:
				return False
			try:
				self.input_pipe = open(name + "out", "rb", 0)
				self.output_pipe = open(name + "in", "wb", 0)
				self.status_pipe = open(name + "st", "wb", 0)
			except (IOError, OSError):
				self.elten_close_pipes()
				if stopThreads or read_pipe_id() != pipeid:
					return False
				if attempt == 2:
					log.exception("Elten: opening pipes")
					discard_pipe_id(pipeid)
					return False
				time.sleep(0.1)
			else:
				self.pipe_id = pipeid
				return True

	def elten_thread(self):
		while not stopThreads:
			try:
				if self.pipe_id:
					if(appModuleHandler.getAppModuleForNVDAObject(api.getForegroundObject())==eltenmod): time.sleep(0.001)
					else: time.sleep(0.1)
					str=self.input_pipe.readline()
					if stopThreads: break
					if(len(str)>0):
						if(is_python_3_or_above): str=str.decode("utf-8", errors="ignore")
						j = json.loads(str)
						id=j['id']
						asnc=False
						if('async' in j): asnc=j['async']
						j=elten_command(j)
						j['id']=id
						if(asnc!=False): j['msgtype']=1
						w=json.dumps(j)+"\n"
						if(is_python_3_or_above): w=w.encode("utf-8")
						if(asnc==False): self.output_pipe.write(w)
						else: eltenqueue['returns'].append(w)
					else:
						raise EOFError()
				else:
					time.sleep(0.1)
				if stopThreads: break
				if os.path.isfile(pipe_file):
					pipeid = read_pipe_id()
					if pipeid and pipeid != self.pipe_id:
						self.elten_close_pipes()
						if self.elten_open_pipes(pipeid) and not stopThreads:
							eltenqueue["statuses"].extend(connectionStatuses)
							self.queue_stop.clear()
							self.queue_thread = threading.Thread(target=self.elten_queue_thread, args=(self.status_pipe, pipeid))
							self.queue_thread.daemon = True
							self.queue_thread.start()
				elif self.pipe_id:
					raise EOFError()
				continue
			except (IOError, OSError, EOFError):
				pass
			except Exception:
				if not stopThreads:
					log.exception("Elten: main thread")
			self.elten_close_pipes()
		self.elten_close_pipes()

	def elten_braille_thread(self):
		global eltenmod
		global eltenbraille
		global eltenbrailletext
		oldbraille=eltenbrailletext
		while not stopThreads:
			time.sleep(0.1)
			if stopThreads: break
			handler = braille.handler
			if handler is not None and eltenmod is not None and eltenbraille is not None:
				active = "braille" in layers and appModuleHandler.getAppModuleForNVDAObject(api.getForegroundObject()) is eltenmod
				if active and handler.buffer is handler.mainBuffer:
					handler.buffer = eltenbraille
					queueHandler.queueFunction(queueHandler.eventQueue, handler.update)
				elif not active and handler.buffer is eltenbraille:
					handler.buffer = handler.mainBuffer
					queueHandler.queueFunction(queueHandler.eventQueue, handler.update)
				if oldbraille!=eltenbrailletext:
					oldbraille=eltenbrailletext
					queueHandler.queueFunction(queueHandler.eventQueue,handler.update)

	def elten_queue_thread(self, eltenpipest, pipeid):
		lastSend=0
		while not stopThreads and not self.queue_stop.wait(0.01):
			try:
				if(len(eltenqueue['gestures'])>0):
					r=eltenqueue['gestures'][:]
					eltenqueue['gestures']=[]
					j={'msgtype':2, 'gestures':r}
					w=json.dumps(j)+"\n"
					if(is_python_3_or_above): w=w.encode("utf-8")
					eltenpipest.write(w)
					lastSend=time.time()
				if(len(eltenqueue['indexes'])>0):
					r=eltenqueue['indexes'][:]
					eltenqueue['indexes']=[]
					j={'msgtype':3, 'indexes':r}
					w=json.dumps(j)+"\n"
					if(is_python_3_or_above): w=w.encode("utf-8")
					eltenpipest.write(w)
					lastSend=time.time()
				if(len(eltenqueue['statuses'])>0):
					r=eltenqueue['statuses'][:]
					j={'msgtype':4, 'statuses':r}
					w=json.dumps(j)+"\n"
					if(is_python_3_or_above): w=w.encode("utf-8")
					eltenpipest.write(w)
					del eltenqueue['statuses'][:len(r)]
					lastSend=time.time()
				if(len(eltenqueue['returns'])>0):
					r=eltenqueue['returns'][:]
					eltenqueue['returns']=[]
					for w in r:
						eltenpipest.write(w)
					lastSend=time.time()
				if(lastSend<time.time()-1 and appModuleHandler.getAppModuleForNVDAObject(api.getForegroundObject())==eltenmod):
					eltenqueue['statuses'].append("noop")
					lastSend=time.time()
			except Exception:
				if not stopThreads and not self.queue_stop.is_set():
					log.exception("Elten: queue thread")
					if discard_pipe_id(pipeid): return
					time.sleep(0.05)

	def __init__(self, *args, **kwargs):
		global stopThreads
		super(GlobalPlugin, self).__init__(*args, **kwargs)
		stopThreads = False
		self.pipe_id = None
		self.input_pipe = self.output_pipe = self.status_pipe = None
		self.queue_stop = threading.Event()
		self.queue_thread = None
		self.command_thread = threading.Thread(target=self.elten_thread)
		self.braille_thread = threading.Thread(target=self.elten_braille_thread)
		for worker in (self.command_thread, self.braille_thread):
			worker.daemon = True
			worker.start()

	def terminate(self):
		global stopThreads
		stopThreads = True
		join_pipe_thread(self.command_thread)
		self.braille_thread.join()
		set_layers(())

def elten_command(ac):
	global eltenmod
	global eltenbraille
	global eltenbrailletext
	global eltenindex
	global eltenindexid
	global eltenqueue
	try:
		action = ac.get("ac")
		if action in ("speak", "speakspelling", "speakindexed", "stop", "isspeaking", "getindex") and "speech" not in layers:
			return {}
		if action in ("braille", "braillepos") and "braille" not in layers:
			return {}
		if action is None: return {}
		if(ac['ac']=="speak"):
			eltenindex=None
			eltenindexid=None
			text=""
			if('text' in ac): text=ac['text']
			if(speech.isBlank(text)==False): queueHandler.queueFunction(queueHandler.eventQueue,speech.speakText,text)
		if(ac['ac']=="speakspelling"):
			eltenindex=None
			eltenindexid=None
			text=""
			if('text' in ac): text=ac['text']
			if(len(text)>0): queueHandler.queueFunction(queueHandler.eventQueue,speech.speakSpelling,text)
		if(ac['ac']=="speakindexed"):
			eltenindex=None
			eltenindexid=None
			texts=[]
			indexes=[]
			indid=None
			if('texts' in ac): texts=ac['texts']
			if('indexes' in ac): indexes=ac['indexes']
			if('indid' in ac): indid=ac['indid']
			v=[]
			text_added = False
			for i in range(0, len(texts)):
				if is_python_3_or_above:
					if(speech.isBlank(texts[i])): continue
					if(i<len(indexes)): v.append(EltenIndexCallback(indexes[i], indid))
					if(i<len(indexes) and i>0 and texts[i-1]!="" and texts[i-1][-1]=="\n") and speech.commands is not None and text_added:
						v.append(speech.commands.EndUtteranceCommand())
						text_added = False
				else:
					eltenindexid=indid
					if(i<len(indexes)):
						eltenindex = indexes[i]
						v.append(speech.IndexCommand(indexes[i]))
				v.append(texts[i].replace("\n", " "))
				text_added = True
			log.info(v.__repr__())
			queueHandler.queueFunction(queueHandler.eventQueue,speech.cancelSpeech)
			queueHandler.queueFunction(queueHandler.eventQueue,speech.speak,v)
		if(ac['ac']=='stop'):
			queueHandler.queueFunction(queueHandler.eventQueue,speech.cancelSpeech)
			eltenindex=None
			eltenindexid=None
		if(ac['ac']=='sleepmode'):
			st=eltenmod.sleepMode
			if('st' in ac): st=ac['st']
			eltenmod.sleepMode=st
			return {'st': st}
		if action == "init":
			set_layers(())
			eltenmod = appModuleHandler.getAppModuleFromProcessID(ac["pid"])
			set_layers(ac.get("layers", LAYERS))
			return {}
		if action == "layers":
			set_layers(ac["layers"])
			return {}
		if(ac['ac']=='braille'):
			text=""
			if('text' in ac): text=ac['text']
			if('type' in ac and 'index' in ac):
				if ac['type']==-1: text=eltenbrailletext[:ac['index']]+eltenbrailletext[ac['index']+1:]
				elif ac['type']==1: text=eltenbrailletext[:ac['index']]+text+eltenbrailletext[ac['index']:]
			eltenbrailletext=text+" "
			regions=[]
			for phrase in re.split("([.,:/\n?!])", eltenbrailletext):
				if phrase=="": continue
				if len(regions)>10000: continue;
				region=braille.TextRegion(phrase)
				if hasattr(region, 'parseUndefinedChars'): region.parseUndefinedChars=False
				region.update()
				regions.append(region)
			eltenbraille.regions=regions
			if('pos' in ac): 
				poses = eltenbraille.rawToBraillePos
				if(ac['pos']<len(text) and ac['pos']<len(poses)):
					reg, pos = eltenbraille.bufferPosToRegionPos(poses[ac['pos']])
					eltenbraille.scrollTo(reg, pos)
			if('cursor' in ac and ac['cursor'] is not None):
				poses = eltenbraille.rawToBraillePos
				reg, pos = eltenbraille.bufferPosToRegionPos(poses[ac['cursor']])
				reg.cursorPos=reg.brailleToRawPos[pos]
				reg.update()
			eltenbraille.update()
			braille.handler.update()
		if(ac['ac']=='braillepos' and 'pos' in ac and len(eltenbraille.regions)>0):
			poses = eltenbraille.rawToBraillePos
			if(ac['pos']<len(poses)):
				reg, pos = eltenbraille.bufferPosToRegionPos(poses[ac['pos']])
				eltenbraille.scrollTo(reg, pos)
				reg.update()
			if('cursor' in ac and ac['cursor'] is not None):
				reg, pos = eltenbraille.bufferPosToRegionPos(poses[ac['cursor']])
				reg.cursorPos=reg.brailleToRawPos[pos]
				reg.update()
			eltenbraille.update()
			braille.handler.update()
		if ac['ac'] == 'isspeaking' and 'isspeaking' in connectionStatuses:
			done = threading.Event()
			queueHandler.queueFunction(queueHandler.eventQueue, done.set, _immediate=True)
			if done.wait(0.5):
				return {'speaking': speech.isSpeaking()}
		if(ac['ac']=='getversion'):
			return {'version': 46}
		if(ac['ac']=='getnvdaversion'):
			return {'version': buildVersion.version}
		if(ac['ac']=='getindex'):
			if(is_python_3_or_above):
				return {'index': eltenindex, 'indid': eltenindexid}
			else:
				return {'index': speech.getLastSpeechIndex() if eltenindex is not None else None, 'indid': eltenindexid}
	except Exception as Argument:
		log.exception("Elten: command thread")
		return {}
	return {}
