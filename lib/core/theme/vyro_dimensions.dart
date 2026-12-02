import 'package:flutter/material.dart';

class VyroDimensions {
  VyroDimensions._();

  // Official VYRO radius scale (8 / 14 / 18 / 24 px)
  static const radiusSmall = BorderRadius.all(Radius.circular(8));
  static const radiusMedium = BorderRadius.all(Radius.circular(14));
  static const radiusLarge = BorderRadius.all(Radius.circular(18));
  static const radiusExtraLarge = BorderRadius.all(Radius.circular(24));
  static const radiusFull = BorderRadius.all(Radius.circular(100));

  // Spacing (multiples of 4)
  static const double space1 = 4;
  static const double space2 = 8;
  static const double space3 = 12;
  static const double space4 = 16;
  static const double space5 = 20;
  static const double space6 = 24;
  static const double space8 = 32;
  static const double space10 = 40;

  // Components
  static const double buttonHeight = 52;
  static const double inputHeight = 52;
  static const double navigationHeight = 72;
  static const double iconSize = 22;
  static const double smallIconSize = 18;

  // Elevation
  static const double cardElevation = 0;
  static const double modalElevation = 4;
}
