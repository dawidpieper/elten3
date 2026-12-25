// Part of Elten. Licensed under GPL-3.0-or-later.
// Windows System Media Transport Controls for a desktop window.
#include <windows.h>
#include <roapi.h>
#include <windows.media.h>
#include <systemmediatransportcontrolsinterop.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>
#include <new>

namespace {
using namespace ABI::Windows::Media;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
using ButtonHandler = ABI::Windows::Foundation::ITypedEventHandler<
    SystemMediaTransportControls *, SystemMediaTransportControlsButtonPressedEventArgs *>;

// Windows can invoke the delegate on a COM thread. Only post a message there.
// Each subscription keeps its original generation, even during a track change.
class Buttons final : public ButtonHandler {
  LONG references = 1;

public:
  const HWND window;
  const UINT message, generation;
  const DWORD thread = GetCurrentThreadId();

  Buttons(HWND window, UINT message, UINT generation)
      : window(window), message(message), generation(generation) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (iid != IID_IUnknown && iid != __uuidof(ButtonHandler) && iid != __uuidof(IAgileObject))
      return E_NOINTERFACE;
    *out = static_cast<ButtonHandler *>(this);
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&references); }
  ULONG STDMETHODCALLTYPE Release() override {
    const auto count = InterlockedDecrement(&references);
    if (!count) delete this;
    return count;
  }
  HRESULT STDMETHODCALLTYPE Invoke(ISystemMediaTransportControls *,
      ISystemMediaTransportControlsButtonPressedEventArgs *args) override {
    SystemMediaTransportControlsButton button;
    if (args && SUCCEEDED(args->get_Button(&button)))
      PostMessageW(window, message, generation, static_cast<LPARAM>(button));
    return S_OK;
  }
};

ComPtr<ISystemMediaTransportControls> controls;
ComPtr<Buttons> handler;
EventRegistrationToken token{};
bool initialized = false;

void closeControls() {
  if (handler) controls->remove_ButtonPressed(token);
  handler.Reset();
  if (controls) controls->put_IsEnabled(FALSE);
  controls.Reset();
  if (initialized) RoUninitialize();
  initialized = false;
}

HRESULT openControls(HWND window, UINT message, UINT generation) {
  HRESULT hr = RoInitialize(RO_INIT_SINGLETHREADED);
  if (hr == RPC_E_CHANGED_MODE) hr = RoInitialize(RO_INIT_MULTITHREADED);
  if (FAILED(hr)) return hr;
  initialized = true;
  ComPtr<ISystemMediaTransportControlsInterop> factory;
  HStringReference name(RuntimeClass_Windows_Media_SystemMediaTransportControls);
  hr = RoGetActivationFactory(name.Get(), IID_PPV_ARGS(&factory));
  if (FAILED(hr)) return hr;
  hr = factory->GetForWindow(window, IID_PPV_ARGS(&controls));
  if (FAILED(hr)) return hr;
  if (FAILED(hr = controls->put_IsEnabled(FALSE))) return hr;
  if (FAILED(hr = controls->put_IsPlayEnabled(TRUE))) return hr;

  // Publish only the application name, never the source URL or message text.
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> display;
  ComPtr<IMusicDisplayProperties> music;
  if (SUCCEEDED(controls->get_DisplayUpdater(&display)) && display &&
      SUCCEEDED(display->put_Type(MediaPlaybackType_Music)) &&
      SUCCEEDED(display->get_MusicProperties(&music)) && music &&
      SUCCEEDED(music->put_Title(HStringReference(L"Elten").Get()))) display->Update();

  ComPtr<Buttons> buttons;
  buttons.Attach(new (std::nothrow) Buttons(window, message, generation));
  if (!buttons) return E_OUTOFMEMORY;
  hr = controls->add_ButtonPressed(buttons.Get(), &token);
  if (FAILED(hr)) return hr;
  handler = buttons;
  return S_OK;
}
} // namespace

// Call on the window thread with a private WM_APP message and a new nonzero
// generation for each selection. States: 1 playing, 2 paused, 3 stopped (replay).
// Pass 0 to release before destroying the window. Discard messages whose WPARAM
// differs from the current generation. LPARAM is SystemMediaTransportControlsButton.
extern "C" __declspec(dllexport) HRESULT __cdecl EltenMediaSync(
    HWND window, UINT message, UINT generation, int state) {
  if (handler && handler->thread != GetCurrentThreadId()) return RPC_E_WRONG_THREAD;
  if (state == 0) {
    closeControls();
    return S_OK;
  }
  if (!generation || message < WM_APP || message > 0xbfff || state < 1 || state > 3 ||
      GetWindowThreadProcessId(window, nullptr) != GetCurrentThreadId()) return E_INVALIDARG;

  if (handler && (handler->window != window || handler->message != message ||
                  handler->generation != generation)) closeControls();
  HRESULT hr = handler ? S_OK : openControls(window, message, generation);
  if (SUCCEEDED(hr)) hr = controls->put_IsPauseEnabled(state != 3);
  if (SUCCEEDED(hr)) hr = controls->put_IsStopEnabled(state != 3);
  const auto status = state == 1 ? MediaPlaybackStatus_Playing :
                      state == 2 ? MediaPlaybackStatus_Paused : MediaPlaybackStatus_Stopped;
  if (SUCCEEDED(hr)) hr = controls->put_PlaybackStatus(status);
  if (SUCCEEDED(hr)) hr = controls->put_IsEnabled(TRUE);
  if (FAILED(hr)) closeControls();
  return hr;
}
