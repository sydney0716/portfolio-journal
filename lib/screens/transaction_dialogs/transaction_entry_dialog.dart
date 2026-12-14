part of '../transactions_screen.dart';

class _TransactionDialog extends StatefulWidget {
  const _TransactionDialog({
    required this.assets,
    required this.availableQuantities,
    required this.onSave,
  });

  final List<Asset> assets;
  final Map<String, double> availableQuantities;
  final Future<void> Function(TransactionRecord) onSave;

  @override
  State<_TransactionDialog> createState() => _TransactionDialogState();
}

class _TransactionDialogState extends State<_TransactionDialog> {
  bool _saving = false;
  String? _saveError;
  final _formKey = GlobalKey<FormState>();
  Asset? _asset;
  var _creatingAsset = false;
  var _assetType = AssetType.stock;
  TransactionType _type = TransactionType.buy;
  late final TextEditingController _date = TextEditingController(
    text: _formatDateInput(DateTime.now()),
  );
  final _assetTicker = TextEditingController();
  final _assetName = TextEditingController();
  final _assetMarket = TextEditingController(text: 'US');
  final _assetSector = TextEditingController(text: 'Other');
  final _quantity = TextEditingController();
  final _price = TextEditingController();
  final _fees = TextEditingController(text: '0');
  final _tax = TextEditingController(text: '0');
  final _memo = TextEditingController();
  String _assetCurrency = 'USD';
  String _currency = 'KRW';
  String _linkedCurrency = 'USD';

  @override
  void initState() {
    super.initState();
    if (widget.assets.isEmpty) {
      _creatingAsset = true;
    } else {
      _asset = widget.assets.first;
    }
  }

  bool get _requiresQuantity => _type.requiresQuantity;
  bool get _isCashEntry {
    return _type == TransactionType.deposit ||
        _type == TransactionType.withdrawal ||
        _type == TransactionType.interest ||
        _type == TransactionType.tax ||
        _type == TransactionType.fee ||
        _type == TransactionType.exchange;
  }

  bool get _hasRequiredAsset {
    if (_isCashEntry) return true;
    if (_type == TransactionType.buy && _creatingAsset) return true;
    return _asset != null;
  }

  bool get _allowsLinkedFeesAndTax {
    return switch (_type) {
      TransactionType.buy ||
      TransactionType.sell ||
      TransactionType.dividend ||
      TransactionType.exchange => true,
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => false,
    };
  }

  String get _quantityLabel {
    return switch (_type) {
      TransactionType.dividend => 'Shares held',
      TransactionType.buy || TransactionType.sell => 'Quantity',
      TransactionType.exchange => 'Target Amount',
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => 'Quantity',
    };
  }

  String get _priceLabel {
    return switch (_type) {
      TransactionType.dividend => 'Dividend per share',
      TransactionType.exchange => 'Exchange Rate',
      TransactionType.deposit ||
      TransactionType.withdrawal ||
      TransactionType.fee ||
      TransactionType.tax ||
      TransactionType.interest => 'Amount',
      TransactionType.buy || TransactionType.sell => 'Price',
    };
  }

  @override
  void dispose() {
    _date.dispose();
    _assetTicker.dispose();
    _assetName.dispose();
    _assetMarket.dispose();
    _assetSector.dispose();
    _quantity.dispose();
    _price.dispose();
    _fees.dispose();
    _tax.dispose();
    _memo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Record ledger entry'),
        scrollable: true,
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_saveError != null)
                    Text(
                      _saveError!,
                      key: const Key('transaction-save-error'),
                      style: textTheme.bodyMedium?.copyWith(
                        color: AppTheme.negative,
                      ),
                    ),
                  TextFormField(
                    key: const Key('transaction-date-field'),
                    controller: _date,
                    decoration: InputDecoration(
                      labelText: 'Date',
                      suffixIcon: IconButton(
                        tooltip: 'Choose date',
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today_outlined),
                      ),
                    ),
                    readOnly: true,
                    validator: _validateDate,
                    onTap: _pickDate,
                  ),
                  const SizedBox(height: AppTheme.space12),
                  DropdownButtonFormField<TransactionType>(
                    key: const Key('transaction-type-field'),
                    initialValue: _type,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: [
                      for (final type in TransactionType.values)
                        DropdownMenuItem(value: type, child: Text(type.label)),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _type = value;
                        if (value == TransactionType.buy &&
                            widget.assets.isEmpty) {
                          _creatingAsset = true;
                        } else if (value != TransactionType.buy) {
                          _creatingAsset = false;
                        }
                      });
                    },
                  ),
                  if (_type == TransactionType.exchange) ...[
                    const SizedBox(height: AppTheme.space12),
                    DropdownButtonFormField<String>(
                      key: const Key('transaction-linked-currency-field'),
                      initialValue: _linkedCurrency,
                      decoration: const InputDecoration(
                        labelText: 'From Currency (Sold)',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'KRW',
                          child: Text('KRW (Korean Won)'),
                        ),
                        DropdownMenuItem(
                          value: 'USD',
                          child: Text('USD (US Dollar)'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _linkedCurrency = value);
                        }
                      },
                    ),
                    const SizedBox(height: AppTheme.space12),
                    DropdownButtonFormField<String>(
                      key: const Key('transaction-currency-field'),
                      initialValue: _currency,
                      decoration: const InputDecoration(
                        labelText: 'To Currency (Bought)',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'KRW',
                          child: Text('KRW (Korean Won)'),
                        ),
                        DropdownMenuItem(
                          value: 'USD',
                          child: Text('USD (US Dollar)'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _currency = value);
                      },
                      validator: (value) {
                        if (value == _linkedCurrency) {
                          return 'Choose different currencies';
                        }
                        return null;
                      },
                    ),
                  ] else if (_type == TransactionType.deposit ||
                      _type == TransactionType.withdrawal ||
                      _type == TransactionType.interest ||
                      _type == TransactionType.tax ||
                      _type == TransactionType.fee) ...[
                    const SizedBox(height: AppTheme.space12),
                    DropdownButtonFormField<String>(
                      key: const Key('transaction-currency-field'),
                      initialValue: _currency,
                      decoration: const InputDecoration(labelText: 'Currency'),
                      items: const [
                        DropdownMenuItem(
                          value: 'KRW',
                          child: Text('KRW (Korean Won)'),
                        ),
                        DropdownMenuItem(
                          value: 'USD',
                          child: Text('USD (US Dollar)'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _currency = value);
                      },
                    ),
                  ] else ...[
                    if (_creatingAsset && _type == TransactionType.buy) ...[
                      const SizedBox(height: AppTheme.space12),
                      TextFormField(
                        key: const Key('transaction-new-asset-ticker-field'),
                        controller: _assetTicker,
                        decoration: const InputDecoration(labelText: 'Ticker'),
                        textCapitalization: TextCapitalization.characters,
                        validator: (value) =>
                            _validateRequiredText(value, 'Ticker'),
                      ),
                      const SizedBox(height: AppTheme.space12),
                      TextFormField(
                        key: const Key('transaction-new-asset-name-field'),
                        controller: _assetName,
                        decoration: const InputDecoration(
                          labelText: 'Asset name',
                        ),
                        validator: (value) =>
                            _validateRequiredText(value, 'Asset name'),
                      ),
                      const SizedBox(height: AppTheme.space12),
                      DropdownButtonFormField<AssetType>(
                        key: const Key('transaction-new-asset-type-field'),
                        initialValue: _assetType,
                        decoration: const InputDecoration(
                          labelText: 'Asset type',
                        ),
                        items: [
                          for (final type in AssetType.values)
                            if (type != AssetType.cash)
                              DropdownMenuItem(
                                value: type,
                                child: Text(_assetTypeLabel(type)),
                              ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _assetType = value);
                        },
                      ),
                      const SizedBox(height: AppTheme.space12),
                      TextFormField(
                        key: const Key('transaction-new-asset-market-field'),
                        controller: _assetMarket,
                        decoration: const InputDecoration(labelText: 'Market'),
                        textCapitalization: TextCapitalization.characters,
                        validator: (value) =>
                            _validateRequiredText(value, 'Market'),
                      ),
                      const SizedBox(height: AppTheme.space12),
                      TextFormField(
                        key: const Key('transaction-new-asset-sector-field'),
                        controller: _assetSector,
                        decoration: const InputDecoration(labelText: 'Sector'),
                        validator: (value) =>
                            _validateRequiredText(value, 'Sector'),
                      ),
                      const SizedBox(height: AppTheme.space12),
                      DropdownButtonFormField<String>(
                        key: const Key('transaction-new-asset-currency-field'),
                        initialValue: _assetCurrency,
                        decoration: const InputDecoration(
                          labelText: 'Currency',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'KRW',
                            child: Text('KRW (Korean Won)'),
                          ),
                          DropdownMenuItem(
                            value: 'USD',
                            child: Text('USD (US Dollar)'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _assetCurrency = value);
                          }
                        },
                      ),
                    ] else if (widget.assets.isNotEmpty) ...[
                      const SizedBox(height: AppTheme.space12),
                      DropdownButtonFormField<Asset>(
                        key: const Key('transaction-asset-field'),
                        initialValue: _asset,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Asset'),
                        items: [
                          for (final asset in widget.assets)
                            DropdownMenuItem(
                              value: asset,
                              child: Text(
                                '${asset.ticker} ${asset.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _asset = value);
                        },
                      ),
                    ] else ...[
                      const SizedBox(height: AppTheme.space12),
                      const Text(
                        'No saved assets are available. Choose Buy to create one.',
                      ),
                    ],
                    if (_type == TransactionType.buy &&
                        widget.assets.isNotEmpty) ...[
                      const SizedBox(height: AppTheme.space8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: const Key('transaction-toggle-new-asset-button'),
                          onPressed: () {
                            setState(() {
                              _creatingAsset = !_creatingAsset;
                              _asset ??= widget.assets.first;
                            });
                          },
                          child: Text(
                            _creatingAsset
                                ? 'Choose saved asset'
                                : 'Create new asset',
                          ),
                        ),
                      ),
                    ],
                  ],
                  if (_requiresQuantity) ...[
                    const SizedBox(height: AppTheme.space12),
                    TextFormField(
                      key: const Key('transaction-quantity-field'),
                      controller: _quantity,
                      decoration: InputDecoration(labelText: _quantityLabel),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: _validateQuantity,
                    ),
                  ],
                  const SizedBox(height: AppTheme.space12),
                  TextFormField(
                    key: const Key('transaction-price-field'),
                    controller: _price,
                    decoration: InputDecoration(labelText: _priceLabel),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    validator: (value) =>
                        _validatePositiveNumber(value, _priceLabel),
                  ),
                  if (_allowsLinkedFeesAndTax) ...[
                    const SizedBox(height: AppTheme.space12),
                    TextFormField(
                      key: const Key('transaction-fees-field'),
                      controller: _fees,
                      decoration: const InputDecoration(labelText: 'Fees'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) =>
                          _validateNonNegativeNumber(value, 'Fees'),
                    ),
                    const SizedBox(height: AppTheme.space12),
                    TextFormField(
                      key: const Key('transaction-tax-field'),
                      controller: _tax,
                      decoration: const InputDecoration(labelText: 'Tax'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) =>
                          _validateNonNegativeNumber(value, 'Tax'),
                    ),
                  ],
                  const SizedBox(height: AppTheme.space12),
                  TextField(
                    key: const Key('transaction-memo-field'),
                    controller: _memo,
                    decoration: const InputDecoration(labelText: 'Memo'),
                    maxLines: 3,
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('transaction-save-button'),
            onPressed: _hasRequiredAsset && !_saving ? _save : null,
            child: const Text('Save entry'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDate() async {
    final today = _dateOnly(DateTime.now());
    final initialDate = _parseDateInput(_date.text);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate == null || initialDate.isAfter(today)
          ? today
          : initialDate,
      firstDate: DateTime(1970),
      lastDate: today,
    );
    if (picked != null && mounted) {
      setState(() {
        _date.text = _formatDateInput(picked);
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });

    final targetAsset = _isCashEntry
        ? Asset(
            ticker: _currency,
            name: _currency,
            type: AssetType.cash,
            market: _currency == 'USD' ? 'US' : 'KR',
            sector: 'Cash',
            currency: _currency,
          )
        : _creatingAsset
        ? Asset(
            ticker: _assetTicker.text.trim().toUpperCase(),
            name: _assetName.text.trim(),
            type: _assetType,
            market: _assetMarket.text.trim().toUpperCase(),
            sector: _assetSector.text.trim(),
            currency: _assetCurrency,
          )
        : _asset!;

    final transaction = TransactionRecord(
      id: 'txn-${DateTime.now().microsecondsSinceEpoch}',
      asset: targetAsset,
      type: _type,
      date: _parseDateInput(_date.text)!,
      quantity: _requiresQuantity ? _parseNumber(_quantity.text)! : 1,
      price: _parseNumber(_price.text)!,
      fees: _allowsLinkedFeesAndTax ? _parseNumber(_fees.text)! : 0,
      tax: _allowsLinkedFeesAndTax ? _parseNumber(_tax.text)! : 0,
      memo: _memo.text.trim(),
      linkedAsset: _type == TransactionType.exchange
          ? Asset(
              ticker: _linkedCurrency,
              name: _linkedCurrency,
              type: AssetType.cash,
              market: _linkedCurrency == 'USD' ? 'US' : 'KR',
              sector: 'Cash',
              currency: _linkedCurrency,
            )
          : null,
    );

    try {
      await widget.onSave(transaction);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError =
              'Could not save ledger entry. Your draft is kept here; try again.';
        });
      }
    }
  }

  String? _validateDate(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Date is required';
    }
    final date = _parseDateInput(value);
    if (date == null) return 'Use YYYY-MM-DD';
    if (date.isAfter(_dateOnly(DateTime.now()))) {
      return 'Date cannot be in the future';
    }
    return null;
  }

  String? _validateRequiredText(String? value, String label) {
    if (value == null || value.trim().isEmpty) return '$label is required';
    return null;
  }

  String? _validatePositiveNumber(String? value, String label) {
    if (value == null || value.trim().isEmpty) {
      return '$label is required';
    }
    final number = _parseNumber(value);
    if (number == null) return '$label must be a number';
    if (!number.isFinite) return '$label must be finite';
    if (number <= 0) return '$label must be greater than zero';
    return null;
  }

  String? _validateQuantity(String? value) {
    final baseError = _validatePositiveNumber(value, _quantityLabel);
    if (baseError != null) return baseError;
    if (_type != TransactionType.sell) return null;

    final quantity = _parseNumber(value!)!;
    final available = widget.availableQuantities[_asset!.ticker] ?? 0;
    if (quantity > available + 0.000001) {
      return 'Cannot sell more than ${available.toStringAsFixed(2)} available shares';
    }
    return null;
  }

  String? _validateNonNegativeNumber(String? value, String label) {
    if (value == null || value.trim().isEmpty) {
      return '$label is required';
    }
    final number = _parseNumber(value);
    if (number == null) return '$label must be a number';
    if (!number.isFinite) return '$label must be finite';
    if (number < 0) return '$label cannot be negative';
    return null;
  }

  double? _parseNumber(String value) {
    return double.tryParse(value.trim().replaceAll(',', ''));
  }

  String _assetTypeLabel(AssetType type) {
    return switch (type) {
      AssetType.stock => 'Stock',
      AssetType.etf => 'ETF',
      AssetType.crypto => 'Crypto',
      AssetType.other => 'Other',
      AssetType.cash => 'Cash',
    };
  }
}
