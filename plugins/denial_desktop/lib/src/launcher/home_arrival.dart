import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:denial_mobile_ui/home_motion.dart';

final homeArrivalProvider = Provider<HomeArrival>((ref) {
  final arrival = HomeArrival();
  ref.onDispose(arrival.dispose);
  return arrival;
});
