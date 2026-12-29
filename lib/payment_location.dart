import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';
import 'ledger.dart';
import 'style.dart';

String describePaymentLocation(BuildContext context, PaymentLocation place) {
  final time = TimeOfDay.fromDateTime(place.time).format(context);
  final quality = place.accuracy == null
      ? 'Entered manually'
      : 'Estimated within ${place.accuracy!.ceil()} m';
  return '${place.coordinates}\n$quality · ${dayName(place.time)} at $time';
}

Future<PaymentLocation?> readPaymentLocation() async =>
    PaymentLocation.parse(await device.invokeMethod('paymentLocation'));

String paymentLocationError(String code) => switch (code) {
  'location_off' =>
    'Android Location is off. Turn it on for an estimate or enter coordinates manually.',
  'denied' => 'Location permission is off. You can enter coordinates below.',
  _ => 'Couldn’t get a recent location. Try again or enter coordinates.',
};

({double lat, double lon})? parseCoordinates(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final match =
      RegExp(
        r'(?:@|[?&](?:q|ll)=|geo:)(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)',
        caseSensitive: false,
      ).firstMatch(text) ??
      RegExp(
        r'^(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)$',
      ).firstMatch(text);
  if (match == null) return null;
  final lat = double.tryParse(match.group(1)!);
  final lon = double.tryParse(match.group(2)!);
  if (lat == null ||
      !lat.isFinite ||
      lat.abs() > 90 ||
      lon == null ||
      !lon.isFinite ||
      lon.abs() > 180) {
    return null;
  }
  return (lat: lat, lon: lon);
}

class LocationPicker extends StatefulWidget {
  const LocationPicker({
    super.key,
    this.initial,
    this.recentPlaces = const [],
  });
  final PaymentLocation? initial;
  final List<({String label, PaymentLocation location})> recentPlaces;
  @override
  State<LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<LocationPicker> {
  late PaymentLocation? measured = widget.initial;
  late final coordinates = TextEditingController(text: measured?.coordinates);
  bool locating = false;
  String? error;
  bool locationOff = false;

  Future<void> locate() async {
    setState(() {
      locating = true;
      error = null;
      locationOff = false;
    });
    try {
      final fix = await readPaymentLocation();
      if (!mounted || fix == null) return;
      setState(() {
        measured = fix;
        coordinates.text = fix.coordinates;
      });
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          locationOff = e.code == 'location_off';
          error = paymentLocationError(e.code);
        });
      }
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  void confirm() {
    if (measured != null && measured!.coordinates == coordinates.text.trim()) {
      Navigator.pop(context, measured);
      return;
    }
    final parsed = parseCoordinates(coordinates.text);
    if (parsed == null) {
      setState(
        () => error =
            'Enter latitude (−90 to 90), then longitude (−180 to 180), separated by a comma.',
      );
      return;
    }
    Navigator.pop(
      context,
      PaymentLocation(parsed.lat, parsed.lon, DateTime.now()),
    );
  }

  @override
  void dispose() {
    if (locating) unawaited(device.invokeMethod<void>('cancelPaymentLocation'));
    coordinates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Sheet([
    Text('Payment location', style: title(24)),
    const Text(
      'Use your phone’s location if you’re still at the payment place. Otherwise, paste the coordinates from your map.',
    ),
    OutlinedButton.icon(
      onPressed: locating ? null : locate,
      icon: const Icon(Icons.my_location),
      label: Text(locating ? 'Finding location…' : 'Use current location'),
    ),
    TextField(
      controller: coordinates,
      enabled: !locating,
      decoration: const InputDecoration(
        labelText: 'Coordinates or map link',
        hintText: '12.97160, 77.59460',
      ),
      onChanged: (_) => setState(() {
        measured = null;
        error = null;
      }),
    ),
    if (widget.recentPlaces.isNotEmpty) ...[
      Text('Recent places', style: body(13)),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final place in widget.recentPlaces)
            ActionChip(
              label: Text(place.label, overflow: TextOverflow.ellipsis),
              onPressed: locating
                  ? null
                  : () {
                      final picked = PaymentLocation(
                        place.location.latitude,
                        place.location.longitude,
                        DateTime.now(),
                      );
                      setState(() {
                        measured = picked;
                        coordinates.text = picked.coordinates;
                        error = null;
                      });
                    },
            ),
        ],
      ),
    ],
    if (measured case final place?)
      Text(describePaymentLocation(context, place)),
    if (error != null) Text(error!),
    if (locationOff)
      TextButton.icon(
        icon: const Icon(Icons.settings_outlined),
        onPressed: () => device.invokeMethod<bool>('openLocationSettings'),
        label: const Text('Open Android Location settings'),
      ),
    FilledButton(
      onPressed: locating ? null : confirm,
      child: const Text('Use this location'),
    ),
  ]);
}
