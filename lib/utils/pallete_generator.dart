import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:Bloomee/utils/load_image.dart';

Future<PaletteGenerator> getPalleteFromImage(String url) async {
  const placeHolder = AssetImage(AppBrand.artwork);

  try {
    return await PaletteGenerator.fromImageProvider(
      getImageProviderSync(url),
    );
  } catch (e) {
    return await PaletteGenerator.fromImageProvider(placeHolder);
  }
}
