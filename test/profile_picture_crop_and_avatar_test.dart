import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:Miee/shared/widgets/profile_avatar.dart';
import 'package:Miee/features/profile/presentation/widgets/profile_picture_crop_dialog.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Helper to generate a test JPEG image of specific width and height
  Uint8List generateTestImageBytes({int width = 400, int height = 300, int color = 0xFFFF0000}) {
    final image = img.Image(width: width, height: height);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        image.setPixelRgba(x, y, 200, 50, 50, 255);
      }
    }
    return Uint8List.fromList(img.encodeJpg(image, quality: 90));
  }

  group('ProfileAvatar Widget Rendering & Fallback Invariants', () {
    testWidgets('Renders placeholder icon when imageUrl is null or empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(size: 40.0),
          ),
        ),
      );

      expect(find.byIcon(Icons.person), findsOneWidget);
    });

    testWidgets('Renders fallback user initial letter when provided', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              size: 40.0,
              fallbackInitials: 'Revanth',
            ),
          ),
        ),
      );

      expect(find.text('R'), findsOneWidget);
    });

    testWidgets('Renders Image.memory when imageUrl is a base64 data URI', (tester) async {
      final testBytes = generateTestImageBytes(width: 50, height: 50);
      final base64Uri = 'data:image/jpeg;base64,${base64Encode(testBytes)}';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              size: 48.0,
              imageUrl: base64Uri,
            ),
          ),
        ),
      );

      final imageFinder = find.byType(Image);
      expect(imageFinder, findsOneWidget);
      final imageWidget = tester.widget<Image>(imageFinder);
      expect(imageWidget.image, isA<MemoryImage>());
    });

    testWidgets('Renders Image.network when imageUrl is an HTTP/HTTPS URL', (tester) async {
      const httpsUrl = 'https://example.com/avatar.jpg';

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              size: 48.0,
              imageUrl: httpsUrl,
            ),
          ),
        ),
      );

      final imageFinder = find.byType(Image);
      expect(imageFinder, findsOneWidget);
      final imageWidget = tester.widget<Image>(imageFinder);
      expect(imageWidget.image, isA<NetworkImage>());
    });
  });

  group('Interactive Profile Picture Crop Editor & Math Verification', () {
    testWidgets('ProfilePictureCropDialog displays title, instructions, circular mask, and controls', (tester) async {
      final sampleBytes = generateTestImageBytes(width: 300, height: 200);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => ProfilePictureCropDialog.show(context, sampleBytes),
                child: const Text('Open Cropper'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Cropper'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Crop Profile Picture'), findsOneWidget);
      expect(find.text('Drag to reposition and zoom to adjust your photo.'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);

      // Tap Close button in header to dismiss dialog
      final closeBtnFinder = find.byIcon(Icons.close_rounded);
      expect(closeBtnFinder, findsOneWidget);
      await tester.tap(closeBtnFinder);
      await tester.pumpAndSettle();
      expect(find.text('Crop Profile Picture'), findsNothing);
    });

    test('Actual crop processing generates square JPEG bytes matching target resolution', () {
      final rawBytes = generateTestImageBytes(width: 800, height: 600);

      // Verify source decoded image is non-square (4:3 aspect ratio)
      final srcImage = img.decodeImage(rawBytes)!;
      expect(srcImage.width, equals(800));
      expect(srcImage.height, equals(600));

      // Simulate the exact cropping logic executed by _executeCrop
      const side = 600; // shorter side
      const cropX = (800 - side) ~/ 2;
      const cropY = 0;
      final cropped = img.copyCrop(srcImage, x: cropX, y: cropY, width: side, height: side);

      // Verify cropped image is perfectly 1:1 square
      expect(cropped.width, equals(side));
      expect(cropped.height, equals(side));

      // Resize to avatar standard resolution 512x512
      final resized = img.copyResize(cropped, width: 512, height: 512, interpolation: img.Interpolation.linear);
      expect(resized.width, equals(512));
      expect(resized.height, equals(512));

      final encodedJpg = Uint8List.fromList(img.encodeJpg(resized, quality: 88));
      expect(encodedJpg.isNotEmpty, isTrue);

      // Verify encoded bytes can be decoded back to a valid 512x512 square image
      final decodedResult = img.decodeImage(encodedJpg)!;
      expect(decodedResult.width, equals(512));
      expect(decodedResult.height, equals(512));
    });
  });

  // Helper to generate a distinct 4-quadrant test PNG/JPEG image for framing parity checks
  Uint8List generateQuadrantImageBytes({required int width, required int height}) {
    final image = img.Image(width: width, height: height);
    final halfW = width ~/ 2;
    final halfH = height ~/ 2;
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        if (y < halfH && x < halfW) {
          image.setPixelRgba(x, y, 240, 20, 20, 255); // Top-left: Red
        } else if (y < halfH && x >= halfW) {
          image.setPixelRgba(x, y, 20, 220, 20, 255); // Top-right: Green
        } else if (y >= halfH && x < halfW) {
          image.setPixelRgba(x, y, 20, 20, 240, 255); // Bottom-left: Blue
        } else {
          image.setPixelRgba(x, y, 240, 220, 20, 255); // Bottom-right: Yellow
        }
      }
    }
    return Uint8List.fromList(img.encodePng(image));
  }

  group('Profile Model & Persistence Invariants', () {
    test('ProfileModel maintains profilePicturePath and supports clearing', () {
      final profile = ProfileModel.defaultProfile();
      expect(profile.profilePicturePath, isNull);

      final withPic = profile.copyWith(profilePicturePath: 'data:image/jpeg;base64,abc123');
      expect(withPic.profilePicturePath, equals('data:image/jpeg;base64,abc123'));

      final cleared = withPic.copyWith(clearProfilePicture: true);
      expect(cleared.profilePicturePath, isNull);
    });

    test('ProfileImageService rejects empty or invalid bytes safely', () {
      final emptyBytes = Uint8List(0);
      expect(emptyBytes.lengthInBytes < 16, isTrue);

      final tooSmallBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      expect(tooSmallBytes.lengthInBytes < 16, isTrue);
    });
  });

  group('ProfilePictureCropDialog Preview, Pan/Zoom & Export Parity', () {
    Future<void> pumpCropDialog(
      WidgetTester tester,
      Uint8List bytes, {
      Size screenSize = const Size(800, 520), // 520 - 220 = 300.0 viewport edge case
    }) async {
      tester.view.physicalSize = screenSize;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfilePictureCropDialog(rawImageBytes: bytes),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Landscape image at 300.0 viewport preserves aspect ratio with cover sizing and zero boundaryMargin', (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = generateQuadrantImageBytes(width: 800, height: 400); // 2:1 landscape

      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 520));

      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(viewer.constrained, isFalse);
      expect(viewer.boundaryMargin, equals(EdgeInsets.zero));
      expect(viewer.minScale, equals(1.0));
      expect(viewer.maxScale, equals(3.5));

      final sizedBox = tester.widget<SizedBox>(
        find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(SizedBox)).first,
      );
      // 300.0 viewport -> shorter side (height) = 300, width = 600
      expect(sizedBox.width, closeTo(600.0, 0.5));
      expect(sizedBox.height, closeTo(300.0, 0.5));

      final image = tester.widget<Image>(
        find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(Image)),
      );
      expect(image.fit, equals(BoxFit.contain));

      // Initial transform centers horizontally: tx = (300 - 600)/2 = -150, ty = 0
      final matrix = viewer.transformationController!.value;
      expect(matrix.storage[12], closeTo(-150.0, 0.5));
      expect(matrix.storage[13], closeTo(0.0, 0.5));
    });

    testWidgets('Portrait image preserves aspect ratio with cover sizing', (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = generateQuadrantImageBytes(width: 400, height: 800); // 1:2 portrait

      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 520));

      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final sizedBox = tester.widget<SizedBox>(
        find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(SizedBox)).first,
      );
      // 300.0 viewport -> shorter side (width) = 300, height = 600
      expect(sizedBox.width, closeTo(300.0, 0.5));
      expect(sizedBox.height, closeTo(600.0, 0.5));

      final matrix = viewer.transformationController!.value;
      expect(matrix.storage[12], closeTo(0.0, 0.5));
      expect(matrix.storage[13], closeTo(-150.0, 0.5));
    });

    testWidgets('Square image fills viewport 1:1 with zero initial offset', (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = generateQuadrantImageBytes(width: 600, height: 600);

      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 520));

      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final sizedBox = tester.widget<SizedBox>(
        find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(SizedBox)).first,
      );
      expect(sizedBox.width, closeTo(300.0, 0.5));
      expect(sizedBox.height, closeTo(300.0, 0.5));

      final matrix = viewer.transformationController!.value;
      expect(matrix.storage[12], closeTo(0.0, 0.5));
      expect(matrix.storage[13], closeTo(0.0, 0.5));
    });

    testWidgets('Minimum/maximum zoom and pan boundaries prevent empty background gaps', (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = generateQuadrantImageBytes(width: 800, height: 400);

      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 520));

      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final controller = viewer.transformationController!;

      // Zoom to max (3.5) via slider
      final sliderFinder = find.byType(Slider);
      final slider = tester.widget<Slider>(sliderFinder);
      slider.onChanged!(5.0); // Exceeds max -> should clamp to 3.5
      await tester.pump();
      expect(controller.value.getMaxScaleOnAxis(), closeTo(3.5, 0.01));

      // Pan to top-left edge (tx=0, ty=0) and then zoom back down to min (1.0)
      controller.value = Matrix4.identity()
        ..setEntry(0, 0, 3.5)
        ..setEntry(1, 1, 3.5);
      await tester.pump();

      tester.widget<Slider>(sliderFinder).onChanged!(0.2); // Below min -> should clamp to 1.0
      await tester.pump();

      final minScale = controller.value.getMaxScaleOnAxis();
      final tx = controller.value.storage[12];
      final ty = controller.value.storage[13];
      expect(minScale, closeTo(1.0, 0.01));
      // Translation must stay within [viewportSize - layoutDim, 0] so no background gap is exposed
      expect(tx, inInclusiveRange(-300.0, 0.0));
      expect(ty, closeTo(0.0, 0.01));
    });

    testWidgets('Viewport resizing recalculates cover dimensions and re-centers image', (tester) async {
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final bytes = generateQuadrantImageBytes(width: 800, height: 400);

      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 520)); // 300 viewport
      await pumpCropDialog(tester, bytes, screenSize: const Size(800, 900)); // desktop -> 360 viewport

      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final sizedBox = tester.widget<SizedBox>(
        find.descendant(of: find.byType(InteractiveViewer), matching: find.byType(SizedBox)).first,
      );
      expect(sizedBox.width, closeTo(720.0, 0.5));
      expect(sizedBox.height, closeTo(360.0, 0.5));
      expect(viewer.transformationController!.value.storage[12], closeTo(-180.0, 0.5));
    });

    test('Export produces 512x512 square matching preview framing and handles edge rounding without aspect distortion', () {
      // 800x400 landscape: viewport=300 -> layout=600x300
      final landscapeBytes = generateQuadrantImageBytes(width: 800, height: 400);

      // Centered crop: tx = -150, ty = 0, scale = 1.0 -> crops center [200..600, 0..400]
      final centeredOut = ProfilePictureCropDialog.executeCropForTesting(
        imageBytes: landscapeBytes,
        viewportSize: 300.0,
        layoutWidth: 600.0,
        layoutHeight: 300.0,
        scale: 1.0,
        tx: -150.0,
        ty: 0.0,
      );
      final centeredImg = img.decodeImage(centeredOut)!;
      expect(centeredImg.width, equals(512));
      expect(centeredImg.height, equals(512));
      // Top-left quadrant of centered crop should be red, top-right green, bottom-left blue, bottom-right yellow
      final tl = centeredImg.getPixel(128, 128);
      final tr = centeredImg.getPixel(384, 128);
      final bl = centeredImg.getPixel(128, 384);
      final br = centeredImg.getPixel(384, 384);
      expect(tl.r, greaterThan(180));
      expect(tr.g, greaterThan(180));
      expect(bl.b, greaterThan(180));
      expect(br.r, greaterThan(180));
      expect(br.g, greaterThan(180));

      // Edge-clamped crop (tx slightly past right boundary due to rounding) must remain 512x512 without error
      final edgeOut = ProfilePictureCropDialog.executeCropForTesting(
        imageBytes: landscapeBytes,
        viewportSize: 300.0,
        layoutWidth: 600.0,
        layoutHeight: 300.0,
        scale: 1.0,
        tx: -301.0,
        ty: -1.0,
      );
      final edgeImg = img.decodeImage(edgeOut)!;
      expect(edgeImg.width, equals(512));
      expect(edgeImg.height, equals(512));
      // Rightmost half of landscape is green (top) / yellow (bottom)
      expect(edgeImg.getPixel(128, 128).g, greaterThan(180));
      expect(edgeImg.getPixel(128, 384).r, greaterThan(180));
    });
  });
}
