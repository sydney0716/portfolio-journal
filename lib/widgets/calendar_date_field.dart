import 'package:flutter/material.dart';

String formatDateInput(DateTime? date) {
  return date == null ? '' : date.toIso8601String().split('T').first;
}

DateTime dateOnly(DateTime date) {
  return DateTime(date.year, date.month, date.day);
}

DateTime? parseDateInput(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  final parts = text.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;

  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return dateOnly(date);
}

class CalendarDateField extends StatelessWidget {
  const CalendarDateField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.firstDate,
    required this.lastDate,
    this.enabled = true,
    this.validator,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final DateTime firstDate;
  final DateTime lastDate;
  final bool enabled;
  final FormFieldValidator<String>? validator;

  Future<void> _pickDate(BuildContext context) async {
    final initial = parseDateInput(controller.text) ?? dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(firstDate)
          ? firstDate
          : initial.isAfter(lastDate)
          ? lastDate
          : initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null && context.mounted) {
      controller.text = formatDateInput(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: fieldKey,
      controller: controller,
      decoration: InputDecoration(
        labelText: 'Date',
        suffixIcon: IconButton(
          tooltip: 'Choose date',
          onPressed: enabled ? () => _pickDate(context) : null,
          icon: const Icon(Icons.calendar_today_outlined),
        ),
      ),
      enabled: enabled,
      readOnly: true,
      validator: validator,
      onTap: enabled ? () => _pickDate(context) : null,
    );
  }
}
