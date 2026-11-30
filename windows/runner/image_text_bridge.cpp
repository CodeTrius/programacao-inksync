#include "image_text_bridge.h"
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Storage.Streams.h>
#include <algorithm>

ImageTextBridge::ImageTextBridge(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "inksync/image_text", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "recognize") { result->NotImplemented(); return; }
    if (pending_) { result->Error("busy", "Aguarde o reconhecimento atual."); return; }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) { result->Error("invalid", "Imagem indisponivel."); return; }
    const auto entry = args->find(flutter::EncodableValue("path"));
    const auto* path = entry == args->end() ? nullptr : std::get_if<std::string>(&entry->second);
    if (path == nullptr || path->empty()) { result->Error("invalid", "Imagem indisponivel."); return; }
    std::string source = *path;
    std::replace(source.begin(), source.end(), '/', '\\');
    pending_ = std::move(result);
    text_.clear(); error_.clear();
    worker_ = std::thread([this, source]() {
      bool initialized = false;
      try {
        winrt::init_apartment(winrt::apartment_type::multi_threaded);
        initialized = true;
        using namespace winrt::Windows;
        using namespace Graphics::Imaging;
        auto engine = Media::Ocr::OcrEngine::TryCreateFromLanguage(Globalization::Language(L"pt-BR"));
        if (!engine) engine = Media::Ocr::OcrEngine::TryCreateFromUserProfileLanguages();
        if (!engine) {
          error_ = "Instale o reconhecimento de texto do idioma Portugues nas configuracoes de idioma do Windows.";
        } else {
          const auto file = Storage::StorageFile::GetFileFromPathAsync(winrt::to_hstring(source)).get();
          const auto stream = file.OpenAsync(Storage::FileAccessMode::Read).get();
          const auto decoder = BitmapDecoder::CreateAsync(stream).get();
          const auto maximum = Media::Ocr::OcrEngine::MaxImageDimension();
          const double scale = std::min(1.0, static_cast<double>(maximum) /
              std::max(decoder.PixelWidth(), decoder.PixelHeight()));
          BitmapTransform transform;
          transform.ScaledWidth(std::max(1u, static_cast<uint32_t>(decoder.PixelWidth() * scale)));
          transform.ScaledHeight(std::max(1u, static_cast<uint32_t>(decoder.PixelHeight() * scale)));
          const auto bitmap = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
              BitmapAlphaMode::Premultiplied, transform, ExifOrientationMode::RespectExifOrientation,
              ColorManagementMode::DoNotColorManage).get();
          const auto recognized = engine.RecognizeAsync(bitmap).get();
          for (const auto& line : recognized.Lines()) {
            if (!text_.empty()) text_ += "\n";
            text_ += winrt::to_string(line.Text());
          }
          bitmap.Close(); stream.Close();
        }
      } catch (...) { error_ = "Nao foi possivel ler a imagem com o OCR do Windows. Verifique os idiomas instalados."; }
      if (initialized) winrt::uninit_apartment();
      ::PostMessage(window_, kCompleted, 0, 0);
    });
  });
}

void ImageTextBridge::Complete() {
  if (!pending_) return;
  if (worker_.joinable()) worker_.join();
  if (error_.empty()) pending_->Success(flutter::EncodableValue(text_));
  else pending_->Error("recognition", error_);
  pending_.reset();
}

ImageTextBridge::~ImageTextBridge() {
  channel_->SetMethodCallHandler(nullptr);
  if (worker_.joinable()) worker_.join();
  // The engine is still alive here; complete outstanding replies before teardown.
  if (pending_) pending_->Error("closed", "Reconhecimento encerrado.");
}
