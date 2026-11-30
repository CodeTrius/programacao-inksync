#ifndef INKSYNC_IMAGE_TEXT_BRIDGE_H_
#define INKSYNC_IMAGE_TEXT_BRIDGE_H_
#include <windows.h>
#include <flutter/method_channel.h>
#include <memory>
#include <string>
#include <thread>

// The worker only computes. Flutter replies are dispatched on the window thread.
class ImageTextBridge {
 public:
  static constexpr UINT kCompleted = WM_APP + 913;
  ImageTextBridge(flutter::BinaryMessenger* messenger, HWND window);
  ~ImageTextBridge();
  void Complete();
 private:
  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> pending_;
  std::thread worker_;
  std::string text_, error_;
};
#endif
