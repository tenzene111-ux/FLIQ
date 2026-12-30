import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/models/comment.dart';
import '../../core/networking/api_client.dart';
import '../../core/ui/fliq_theme.dart';

/// The comment stickers: the same ids as the server's COMMENT_STICKERS
/// (src/lib/comment-media.ts), with a name for screen readers.
const commentStickers = {
  'laugh': 'Laughing',
  'love': 'In love',
  'wow': 'Surprised',
  'cry': 'Crying',
  'cool': 'Cool',
  'angry': 'Angry',
  'heart': 'Heart',
  'fire': 'Fire',
  'star': 'Star',
  'lol': 'LOL',
  'yes': 'Yes!',
  'nice': 'Nice!',
  'tashi-delek': 'Tashi Delek!',
  'kadrinche': 'Kadrinche!',
};

/// Picks a photo from the gallery for a comment (tests provide a fake).
typedef PickCommentPhoto = Future<XFile?> Function();

PickCommentPhoto commentPhotoPickerOf(BuildContext context) {
  try {
    return Provider.of<PickCommentPhoto>(context, listen: false);
  } on ProviderNotFoundException {
    return () => ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1600,
    );
  }
}

/// The picked photo, ready to upload.
Future<UploadFile> commentPhotoFile(XFile photo) async => UploadFile(
  name: 'photo',
  contentType: switch (photo.path.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    _ => 'image/jpeg',
  },
  length: await photo.length(),
  open: photo.openRead,
);

class CommentSticker extends StatelessWidget {
  const CommentSticker(this.id, {super.key, this.size = 88});
  final String id;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/stickers/$id.svg',
    width: size,
    height: size,
    semanticsLabel: commentStickers[id],
  );
}

/// The photo or sticker in a comment. Tap a photo to see it full screen.
class CommentMedia extends StatelessWidget {
  const CommentMedia({super.key, required this.comment});
  final FliqComment comment;

  @override
  Widget build(BuildContext context) {
    final photo = comment.photoUrl;
    final sticker = comment.sticker;
    if (photo != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: GestureDetector(
          key: Key('comment_photo_${comment.id}'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              fullscreenDialog: true,
              builder: (_) => _PhotoScreen(url: photo),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              photo,
              width: 132,
              height: 176,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 132,
                height: 176,
                color: FliqColors.surface3,
                child: const Icon(Icons.image_outlined),
              ),
            ),
          ),
        ),
      );
    }
    // An older app may not have a newer sticker's picture.
    if (sticker != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: commentStickers.containsKey(sticker)
            ? CommentSticker(sticker)
            : const Text('Sticker', style: TextStyle(color: Colors.white54)),
      );
    }
    return const SizedBox.shrink();
  }
}

class _PhotoScreen extends StatelessWidget {
  const _PhotoScreen({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.black),
    body: Center(child: InteractiveViewer(child: Image.network(url))),
  );
}

/// What's about to be sent, above the comment box, with a ✕ to take it off.
class CommentAttachment extends StatelessWidget {
  const CommentAttachment({
    super.key,
    required this.photo,
    required this.sticker,
    required this.onRemove,
  });
  final XFile? photo;
  final String? sticker;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('comment_attachment'),
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: photo != null
              ? Image.file(
                  File(photo!.path),
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.square(
                    dimension: 56,
                    child: Icon(Icons.image_outlined),
                  ),
                )
              : CommentSticker(sticker!, size: 56),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: const Key('comment_attachment_remove'),
          tooltip: 'Remove',
          visualDensity: VisualDensity.compact,
          onPressed: onRemove,
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    ),
  );
}

/// The sticker grid under the comment box.
class StickerPanel extends StatelessWidget {
  const StickerPanel({super.key, required this.onPick});
  final void Function(String id) onPick;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SizedBox(
      height: 220,
      child: GridView.count(
        crossAxisCount: 5,
        padding: const EdgeInsets.all(10),
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        children: [
          for (final id in commentStickers.keys)
            InkWell(
              key: Key('sticker_$id'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => onPick(id),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: CommentSticker(id),
              ),
            ),
        ],
      ),
    ),
  );
}
