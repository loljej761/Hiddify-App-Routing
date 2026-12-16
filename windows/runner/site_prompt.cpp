#include <windows.h>
#include <dwmapi.h>
#include <algorithm>
#include <string>
#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "gdi32.lib")

namespace site_prompt {
constexpr int kDetails = 101;
constexpr int kHide = 102;
constexpr int kClose = 103;
constexpr wchar_t kClass[] = L"Hiddify.QuickSite.Card";
struct Card {
  const wchar_t* const* labels;
  bool dark;
  bool expanded = false;
  int result = IDCANCEL;
  int dpi = 96;
  RECT work{};
  HWND window = nullptr, title = nullptr, body = nullptr, details = nullptr,
       toggle = nullptr, accept = nullptr, cancel = nullptr, close = nullptr, hide = nullptr;
  HFONT regular = nullptr, heading = nullptr, bold = nullptr;
  HBRUSH background = nullptr;
  COLORREF surface() const { return dark ? RGB(22, 32, 48) : RGB(250, 252, 254); }
  COLORREF ink() const { return dark ? RGB(239, 245, 255) : RGB(22, 35, 54); }
  COLORREF muted() const { return dark ? RGB(188, 203, 222) : RGB(68, 87, 107); }
  COLORREF accent() const { return dark ? RGB(127, 224, 212) : RGB(0, 112, 107); }
  int px(int n) const { return MulDiv(n,dpi,96); }
  HFONT font(int size, int weight) const {
    return CreateFontW(-px(size),0,0,0,weight,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,DEFAULT_PITCH,L"Segoe UI");
  }
  HWND child(const wchar_t* type, const wchar_t* text, DWORD style, int id, HFONT face) {
    HWND h = CreateWindowExW(0,type,text,WS_CHILD|WS_VISIBLE|style,0,0,0,0,window,
      reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)),GetModuleHandleW(nullptr),nullptr);
    SendMessageW(h,WM_SETFONT,reinterpret_cast<WPARAM>(face),TRUE);
    return h;
  }
  HWND button(int id, const wchar_t* label) {
    return child(L"BUTTON",label,WS_TABSTOP|BS_OWNERDRAW,id,bold);
  }
  void create() {
    regular=font(15,FW_NORMAL);
    heading=font(21,FW_SEMIBOLD);
    bold=font(14,FW_SEMIBOLD);
    background=CreateSolidBrush(surface());
    title=child(L"STATIC",labels[1],SS_NOPREFIX,0,heading);
    body=child(L"STATIC",labels[2],SS_NOPREFIX|SS_EDITCONTROL,0,regular);
    close=button(kClose,labels[8]);
    if (*labels[5]) {
      toggle=button(kDetails,labels[5]);
      details=child(L"EDIT",labels[6],ES_MULTILINE|ES_READONLY|ES_AUTOVSCROLL|WS_VSCROLL|WS_TABSTOP,0,regular);
    }
    if (*labels[7]) hide=button(kHide,labels[7]);
    if (*labels[4]) cancel=button(IDCANCEL,labels[4]);
    accept=button(IDOK,labels[3]);
  }
  int measure(const wchar_t* text, HFONT face, int width) const {
    if (!*text) return 0;
    HDC dc=GetDC(window);
    auto old=SelectObject(dc,face);
    RECT r{0,0,width,0};
    DrawTextW(dc,text,-1,&r,DT_CALCRECT|DT_WORDBREAK|DT_NOPREFIX|DT_EDITCONTROL);
    SelectObject(dc,old);
    ReleaseDC(window,dc);
    return r.bottom+px(3);
  }
  void layout() {
    const int width=(std::min)(px(454),static_cast<int>(work.right-work.left)-px(16));
    const int pad=px(24), content=width-2*pad;
    MoveWindow(close,width-px(52),px(12),px(36),px(34),TRUE);
    int y=px(62);
    int h=measure(labels[1],heading,content);
    MoveWindow(title,pad,y,content,h,TRUE);
    y+=h+px(8);
    h=measure(labels[2],regular,content);
    const int reserved=px(96+(toggle?50:0)+(hide?40:0)+(expanded?70:0));
    const int available=(std::max)(px(45),static_cast<int>(work.bottom-work.top)-y-reserved);
    if(h>available){
      h=available;
      if(!(GetWindowLongPtrW(body,GWL_STYLE)&WS_VSCROLL)){
        DestroyWindow(body);
        std::wstring copy;
        for(auto p=labels[2];*p;++p){
          if(*p==L'\n') copy+=L'\r';
          copy+=*p;
        }
        body=child(L"EDIT",copy.c_str(),ES_MULTILINE|ES_READONLY|ES_AUTOVSCROLL|WS_VSCROLL|WS_TABSTOP,0,regular);
      }
    }
    MoveWindow(body,pad,y,content,h,TRUE);
    y+=h;
    if (toggle) {
      y+=px(12);
      MoveWindow(toggle,pad,y,content,px(38),TRUE);
      y+=px(38);
      ShowWindow(details,expanded?SW_SHOW:SW_HIDE);
      if (expanded) {
        y+=px(8);
        h=(std::min)(px(122),(std::max)(px(46),measure(labels[6],regular,content-px(32))));
        h=(std::min)(h,(std::max)(px(32),static_cast<int>(work.bottom-work.top)-y-px(96+(hide?40:0))));
        MoveWindow(details,pad+px(6),y,content-px(12),h,TRUE);
        y+=h;
      }
    }
    y+=px(22);
    const int half=(content-px(10))/2;
    if(hide) {
      MoveWindow(hide,pad,y,content,px(32),TRUE);
      y+=px(8+32);
    }
    if(cancel) MoveWindow(cancel,pad,y,half,px(42),TRUE);
    MoveWindow(accept,cancel?width-pad-half:pad,y,cancel?half:content,px(42),TRUE);
    const int height=y+px(24+42);
    const int x=(work.left+work.right-width)/2;
    const int top=(work.top+work.bottom-height)/2;
    SetWindowPos(window,HWND_TOPMOST,x,top,width,height,SWP_NOACTIVATE);
    InvalidateRect(window,nullptr,TRUE);
  }
  static void round(HDC dc,RECT r,COLORREF color,int radius) {
    auto brush=CreateSolidBrush(color);
    auto old=SelectObject(dc,brush);
    auto pen=SelectObject(dc,GetStockObject(NULL_PEN));
    RoundRect(dc,r.left,r.top,r.right+1,r.bottom+1,radius,radius);
    SelectObject(dc,pen);
    SelectObject(dc,old);
    DeleteObject(brush);
  }
  void draw(const DRAWITEMSTRUCT& item) const {
    const int id=static_cast<int>(item.CtlID);
    auto r=item.rcItem;
    const auto dc=item.hDC;
    FillRect(dc,&r,background);
    const bool primary=id==IDOK;
    const bool plain=id==kClose || id==kHide;
    auto bg=primary?accent():(dark?RGB(37,52,73):RGB(228,237,244));
    if(item.itemState & ODS_SELECTED) bg=primary?RGB(60,163,154):RGB(107,136,157);
    if(!plain || (item.itemState & ODS_SELECTED)) round(dc,r,bg,px(22));
    SetBkMode(dc,TRANSPARENT);
    SetTextColor(dc,primary?surface():(plain?muted():ink()));
    HFONT face=id==kClose?heading:bold;
    auto old=SelectObject(dc,face);
    wchar_t text[160]={};
    GetWindowTextW(item.hwndItem,text,160);
    const UINT flags=DT_SINGLELINE|DT_VCENTER|DT_NOPREFIX;
    if(id==kDetails) {
      r.left+=px(13);
      DrawTextW(dc,text,-1,&r,flags|DT_LEFT);
      r.right-=px(17);
      const int x=r.right,y=(r.bottom+r.top)/2,d=expanded?-px(4):px(4);
      auto pen=CreatePen(PS_SOLID,px(2),accent());
      auto prev=SelectObject(dc,pen);
      MoveToEx(dc,x-px(5),y-d/2,nullptr);LineTo(dc,x,y+d/2);LineTo(dc,x+px(5),y-d/2);
      SelectObject(dc,prev);DeleteObject(pen);
    } else {
      DrawTextW(dc,id==kClose?L"\x00d7":text,-1,&r,flags|DT_CENTER);
    }
    SelectObject(dc,old);
    if((item.itemState & ODS_FOCUS) && !(item.itemState & ODS_NOFOCUSRECT)) {
      RECT focus=item.rcItem;InflateRect(&focus,-px(5),-px(5));DrawFocusRect(dc,&focus);
    }
  }
  void paint() const {
    PAINTSTRUCT ps{};
    HDC dc=BeginPaint(window,&ps);
    FillRect(dc,&ps.rcPaint,background);
    for(int i=0;i<3;i++){
      RECT bar{px(24+9*i),px(31-6*i),px(31+9*i),px(40)};
      round(dc,bar,accent(),px(3));
    }
    auto old=SelectObject(dc,bold);
    SetTextColor(dc,accent());
    SetBkMode(dc,TRANSPARENT);
    RECT label{px(60),px(12),px(290),px(46)};
    DrawTextW(dc,labels[0],-1,&label,DT_SINGLELINE|DT_VCENTER|DT_NOPREFIX);
    SelectObject(dc,old);
    EndPaint(window,&ps);
  }
  ~Card() {
    DeleteObject(regular);DeleteObject(heading);DeleteObject(bold);DeleteObject(background);
  }
};

inline LRESULT CALLBACK Handler(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
  auto card=reinterpret_cast<Card*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
  if(msg==WM_NCCREATE) {
    card=static_cast<Card*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
    SetWindowLongPtrW(hwnd,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(card));
    card->window=hwnd;
  }
  if(card) switch(msg) {
    case WM_PAINT: card->paint();return 0;
    case WM_ERASEBKGND:return 1;
    case WM_CTLCOLORSTATIC:
    case WM_CTLCOLOREDIT: {
      auto dc=reinterpret_cast<HDC>(wp);
      SetTextColor(dc,reinterpret_cast<HWND>(lp)==card->title?card->ink():card->muted());
      SetBkColor(dc,card->surface());
      return reinterpret_cast<LRESULT>(card->background);
    }
    case WM_DRAWITEM:card->draw(*reinterpret_cast<DRAWITEMSTRUCT*>(lp));return TRUE;
    case WM_COMMAND:
      if(HIWORD(wp)!=BN_CLICKED) break;
      if(LOWORD(wp)==kDetails && card->toggle) {
        card->expanded=!card->expanded;card->layout();return 0;
      }
      if(LOWORD(wp)==IDOK || LOWORD(wp)==IDCANCEL || LOWORD(wp)==kClose || LOWORD(wp)==kHide) {
        card->result=LOWORD(wp);DestroyWindow(hwnd);return 0;
      }
      break;
    case WM_CLOSE:DestroyWindow(hwnd);return 0;
    case WM_DESTROY:card->window=nullptr;PostThreadMessageW(GetCurrentThreadId(),WM_NULL,0,0);return 0;
  }
  return DefWindowProcW(hwnd,msg,wp,lp);
}
} // namespace site_prompt

extern "C" __declspec(dllexport) int ShowSiteCard(const wchar_t* const* labels,int dark) {
  using namespace site_prompt;
  WNDCLASSW wc{};
  wc.lpfnWndProc=Handler;
  wc.hInstance=GetModuleHandleW(nullptr);
  wc.lpszClassName=kClass;
  wc.hCursor=LoadCursorW(nullptr,MAKEINTRESOURCEW(32512));
  if (!RegisterClassW(&wc) && GetLastError()!=ERROR_CLASS_ALREADY_EXISTS) return IDCANCEL;
  Card card{labels,dark!=0};
  HWND previous=GetForegroundWindow();
  MONITORINFO info{};
  info.cbSize=sizeof(info);
  if(!GetMonitorInfoW(MonitorFromWindow(previous,MONITOR_DEFAULTTOPRIMARY),&info)) return IDCANCEL;
  card.work=info.rcWork;
  HWND hwnd=CreateWindowExW(WS_EX_TOPMOST|WS_EX_TOOLWINDOW,kClass,labels[0],WS_POPUP|WS_CLIPCHILDREN,
    info.rcWork.left+8,info.rcWork.top+8,100,100,nullptr,nullptr,wc.hInstance,&card);
  if(!hwnd) return IDCANCEL;
  card.dpi=static_cast<int>(GetDpiForWindow(hwnd));
  const int corner=2;
  DwmSetWindowAttribute(hwnd,33,&corner,sizeof(corner));
  card.create();
  card.layout();
  ShowWindow(hwnd,SW_SHOW);
  SetForegroundWindow(hwnd);
  SetFocus(card.cancel?card.cancel:card.accept);
  MSG msg{};
  while(card.window && GetMessageW(&msg,nullptr,0,0)>0) {
    if(!card.window) break;
    if(msg.message==WM_KEYDOWN && msg.wParam==VK_ESCAPE) {DestroyWindow(hwnd);break;}
    if(msg.message==WM_KEYDOWN && msg.wParam==VK_RETURN) {
      const auto focused=GetFocus();
      if(focused && focused!=card.details) SendMessageW(focused,BM_CLICK,0,0);
      continue;
    }
    if(!card.window) break;
    if(!IsDialogMessageW(hwnd,&msg)) {TranslateMessage(&msg);DispatchMessageW(&msg);}
  }
  if(card.window) DestroyWindow(hwnd);
  return card.result;
}
