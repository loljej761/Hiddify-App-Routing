#pragma once
#include <UIAutomation.h>
#include <wrl/client.h>
#include <cwctype>
#include <string>
#pragma comment(lib, "oleaut32.lib")

namespace quick_site {
using Microsoft::WRL::ComPtr;
constexpr int kHotkey = 0x4846;
inline bool Browser(HWND window) {
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return false;
  wchar_t path[1024] = {};
  DWORD length = 1024;
  const BOOL ok = QueryFullProcessImageNameW(process, 0, path, &length);
  CloseHandle(process);
  if (!ok) return false;
  const auto* slash = wcsrchr(path, L'\\');
  if (!slash) return false;
  for (auto name : {L"chrome.exe", L"msedge.exe", L"firefox.exe", L"brave.exe",
                    L"opera.exe", L"browser.exe", L"vivaldi.exe", L"zen.exe",
                    L"librewolf.exe"}) {
    if (_wcsicmp(slash + 1, name) == 0) return true;
  }
  return false;
}

inline std::wstring Take(BSTR value) {
  std::wstring text(value ? value : L"", SysStringLen(value));
  SysFreeString(value);
  return text;
}

// Skip web documents completely. Only browser controls may supply the address.
inline std::wstring Address(IUIAutomationTreeWalker* walker,
                            IUIAutomationElement* parent, int depth, int& budget) {
  if (depth > 20 || budget <= 0) return {};
  ComPtr<IUIAutomationElement> item;
  walker->GetFirstChildElement(parent, &item);
  while (item && --budget >= 0) {
    CONTROLTYPEID type = 0;
    if (SUCCEEDED(item->get_CurrentControlType(&type)) &&
        type != UIA_DocumentControlTypeId && type != UIA_TabItemControlTypeId) {
      if (type == UIA_EditControlTypeId || type == UIA_ComboBoxControlTypeId) {
        BSTR id = nullptr, name = nullptr;
        item->get_CurrentAutomationId(&id);
        item->get_CurrentName(&name);
        const auto key = Take(id);
        const auto title = Take(name);
        BOOL hidden = TRUE, password = TRUE;
        item->get_CurrentIsOffscreen(&hidden);
        item->get_CurrentIsPassword(&password);
        if (!hidden && !password &&
            (key == L"urlbar-input" || key == L"addressEditBox" ||
             key == L"omnibox" || title.find(L"Address and search bar") != std::wstring::npos ||
             title.find(L"Address bar") != std::wstring::npos ||
             title.find(L"Search or enter address") != std::wstring::npos ||
             title.find(L"\u0410\u0434\u0440\u0435\u0441") != std::wstring::npos ||
             title.find(L"\u0430\u0434\u0440\u0435\u0441") != std::wstring::npos ||
             title.find(L"\u0423\u043c\u043d\u0430\u044f \u0441\u0442\u0440\u043e\u043a\u0430") != std::wstring::npos)) {
          ComPtr<IUIAutomationValuePattern> pattern;
          if (SUCCEEDED(item->GetCurrentPatternAs(UIA_ValuePatternId, IID_PPV_ARGS(&pattern))) && pattern) {
            BSTR value = nullptr;
            pattern->get_CurrentValue(&value);
            auto text = Take(value);
            if (!text.empty()) return text;
          }
        }
      }
      auto found = Address(walker, item.Get(), depth + 1, budget);
      if (!found.empty()) return found;
    }
    ComPtr<IUIAutomationElement> next;
    walker->GetNextSiblingElement(item.Get(), &next);
    item = next;
  }
  return {};
}
// Match visible browser error labels without collecting page content or form values.
inline bool TimeoutPage(IUIAutomation* automation, IUIAutomationElement* root) {
  ComPtr<IUIAutomationCondition> match;
  for (const auto* label : {L"ERR_CONNECTION_TIMED_OUT", L"ERR_TIMED_OUT",
                            L"\u0412\u0440\u0435\u043c\u044f \u043e\u0436\u0438\u0434\u0430\u043d\u0438\u044f \u043e\u0442\u0432\u0435\u0442\u0430 \u0438\u0441\u0442\u0435\u043a\u043b\u043e.",
                            L"\u0412\u0440\u0435\u043c\u044f \u043e\u0436\u0438\u0434\u0430\u043d\u0438\u044f \u043e\u0442\u0432\u0435\u0442\u0430 \u0438\u0441\u0442\u0435\u043a\u043b\u043e",
                            L"\u0412\u0440\u0435\u043c\u044f \u043e\u0436\u0438\u0434\u0430\u043d\u0438\u044f \u0441\u043e\u0435\u0434\u0438\u043d\u0435\u043d\u0438\u044f \u0438\u0441\u0442\u0435\u043a\u043b\u043e",
                            L"The connection has timed out"}) {
    VARIANT value{};
    value.vt = VT_BSTR;
    value.bstrVal = SysAllocString(label);
    ComPtr<IUIAutomationCondition> exact;
    const auto hr = automation->CreatePropertyCondition(UIA_NamePropertyId, value, &exact);
    VariantClear(&value);
    if (FAILED(hr)) return false;
    if (!match) {
      match = exact;
    } else {
      ComPtr<IUIAutomationCondition> combined;
      if (FAILED(automation->CreateOrCondition(match.Get(), exact.Get(), &combined))) return false;
      match = combined;
    }
  }
  ComPtr<IUIAutomationElement> found;
  if (FAILED(root->FindFirst(TreeScope_Descendants, match.Get(), &found)) || !found) return false;
  BOOL offscreen = TRUE;
  CONTROLTYPEID type = 0;
  found->get_CurrentIsOffscreen(&offscreen);
  found->get_CurrentControlType(&type);
  return !offscreen && (type == UIA_TextControlTypeId || type == UIA_GroupControlTypeId);
}
inline std::wstring Host(HWND hwnd, bool timeout_only) {
  ComPtr<IUIAutomation> automation;
  ComPtr<IUIAutomationElement> root;
  ComPtr<IUIAutomationTreeWalker> walker;
  if (FAILED(CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&automation))) ||
      FAILED(automation->ElementFromHandle(hwnd, &root)) || !root ||
      FAILED(automation->get_ControlViewWalker(&walker)) || !walker) return {};
  if (timeout_only && !TimeoutPage(automation.Get(), root.Get())) return {};
  int budget = 360;
  auto value = Address(walker.Get(), root.Get(), 0, budget);
  if (value.rfind(L"https://",0)==0) value.erase(0,8);
  else if (value.rfind(L"http://",0)==0) value.erase(0,7);
  else if (value.find(L"://") != std::wstring::npos) return {};
  value = value.substr(0, value.find_first_of(L"/?#"));
  if (value.find_first_of(L"@\\ \r\n\t%") != std::wstring::npos) return {};
  return value;
}
}  // namespace quick_site

// Called only on a Dart worker isolate, never from the platform thread.
extern "C" __declspec(dllexport) int ReadQuickSite(INT_PTR handle, wchar_t* buffer) {
  const bool timeout_only = handle < 0;
  HWND hwnd = reinterpret_cast<HWND>(timeout_only ? -handle : handle);
  if (!hwnd) {
    // The tray owns focus. Use the topmost visible browser, then ask for confirmation.
    for (HWND w = GetTopWindow(nullptr); w; w = GetWindow(w, GW_HWNDNEXT)) {
      if (IsWindowVisible(w) && !IsIconic(w) && quick_site::Browser(w)) {
        hwnd = w;
        break;
      }
    }
  }
  if (!hwnd || !quick_site::Browser(hwnd)) return 0;
  const HRESULT init = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(init)) return 0;
  const auto host = quick_site::Host(hwnd, timeout_only);
  CoUninitialize();
  if (host.empty() || host.size() >= 512) return 0;
  wcscpy_s(buffer, 512, host.c_str());
  return 1;
}
