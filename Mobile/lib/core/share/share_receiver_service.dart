import 'dart:async';
import 'dart:io';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import '../transfers/text_transfer_manager.dart';

enum SharedContentType { text, link, photo, file }

class SharedContent {
  final SharedContentType type;
  final String? text;
  final List<File> files;

  SharedContent({
    required this.type,
    this.text,
    this.files = const [],
  });
}

class ShareReceiverService {
  static StreamSubscription? _intentSubscription;
  static final StreamController<SharedContent> _sharedContentController =
      StreamController<SharedContent>.broadcast();
  static SharedContent? _pendingInitialContent;

  static Stream<SharedContent> get sharedContentStream => _sharedContentController.stream;

  /// Consumes any Share intent received before the UI navigator was ready (cold-start).
  static SharedContent? consumePendingInitialContent() {
    final pending = _pendingInitialContent;
    _pendingInitialContent = null;
    return pending;
  }

  /// Initializes listening to Android Share Target intents (ACTION_SEND and ACTION_SEND_MULTIPLE)
  static void init() {
    // 1. Listen for new intents while app is running
    _intentSubscription?.cancel();
    _intentSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      (List<SharedMediaFile> mediaList) {
        if (mediaList.isNotEmpty) {
          _processMediaList(mediaList, isInitial: false);
        }
      },
      onError: (_) {},
    );

    // 2. Handle initial intent when app was launched from Share sheet
    ReceiveSharingIntent.instance.getInitialMedia().then((List<SharedMediaFile> mediaList) {
      if (mediaList.isNotEmpty) {
        _processMediaList(mediaList, isInitial: true);
        ReceiveSharingIntent.instance.reset();
      }
    }).catchError((_) {});
  }

  static void _processMediaList(List<SharedMediaFile> mediaList, {required bool isInitial}) {
    final files = <File>[];
    String? textContent;

    for (final media in mediaList) {
      if (media.type == SharedMediaType.text || media.type == SharedMediaType.url) {
        if (media.path.isNotEmpty) {
          textContent = media.path;
        }
      } else if (media.path.isNotEmpty) {
        files.add(File(media.path));
      }
    }

    SharedContent? content;
    if (files.isNotEmpty) {
      final isImage = mediaList.any((m) => m.type == SharedMediaType.image);
      content = SharedContent(
        type: isImage ? SharedContentType.photo : SharedContentType.file,
        text: (textContent != null && textContent.isNotEmpty) ? textContent : null,
        files: files,
      );
    } else if (textContent != null && textContent.isNotEmpty) {
      final isUrl = TextTransferManager.isWebUrl(textContent);
      content = SharedContent(
        type: isUrl ? SharedContentType.link : SharedContentType.text,
        text: textContent,
      );
    }

    if (content == null) return;

    if (isInitial && !_sharedContentController.hasListener) {
      _pendingInitialContent = content;
    } else {
      if (isInitial) {
        _pendingInitialContent = content;
      }
      _sharedContentController.add(content);
    }
  }

  static void dispose() {
    _intentSubscription?.cancel();
    _intentSubscription = null;
    _pendingInitialContent = null;
    _sharedContentController.close();
  }
}
