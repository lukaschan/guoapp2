import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core_bridge.dart';
import 'hongguo_account.dart';

Future<HongguoAccount?> showHongguoLogin(
  BuildContext context,
  AppRepository repository,
) => showDialog<HongguoAccount>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _HongguoLoginDialog(repository: repository),
);

class _HongguoLoginDialog extends StatefulWidget {
  const _HongguoLoginDialog({required this.repository});
  final AppRepository repository;

  @override
  State<_HongguoLoginDialog> createState() => _HongguoLoginDialogState();
}

class _HongguoLoginDialogState extends State<_HongguoLoginDialog> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  var _qrMode = false;
  var _busy = false;
  var _cooldown = 0;
  var _sent = false;
  String? _error;
  HongguoLoginStep? _mfa;
  HongguoQrLogin? _qr;
  Timer? _cooldownTimer;
  Timer? _pollTimer;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _cooldownTimer?.cancel();
    _pollTimer?.cancel();
    if (_qr != null) {
      unawaited(widget.repository.hongguoQrCancel(_qr!.loginId));
    }
    unawaited(widget.repository.hongguoPhoneCancel());
    super.dispose();
  }

  void _setBusy(bool busy) {
    if (mounted) setState(() => _busy = busy);
  }

  void _fail(Object error) {
    if (mounted) {
      setState(() {
        _error = error.toString();
        _busy = false;
      });
    }
  }

  void _done(HongguoAccount account) {
    _pollTimer?.cancel();
    if (mounted) Navigator.of(context).pop(account);
  }

  Future<void> _sendCode() async {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 11) {
      setState(() => _error = '请输入正确的 11 位手机号');
      return;
    }
    _setBusy(true);
    setState(() => _error = null);
    try {
      await widget.repository.hongguoPhoneSend(digits);
      if (!mounted) return;
      setState(() {
        _sent = true;
        _cooldown = 60;
        _busy = false;
      });
      _cooldownTimer?.cancel();
      _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _cooldown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _cooldown = 0);
          return;
        }
        setState(() => _cooldown--);
      });
    } catch (error) {
      _fail(error);
    }
  }

  Future<void> _login() async {
    _setBusy(true);
    setState(() => _error = null);
    try {
      final step = await widget.repository.hongguoPhoneLogin(_code.text.trim());
      if (!mounted) return;
      if (step.signedIn) {
        _done(step.account);
      } else if (step.status == 'mfa') {
        setState(() {
          _mfa = step;
          _busy = false;
        });
        _startMfaPolling();
      } else {
        setState(() {
          _error = '登录未完成，请重试';
          _busy = false;
        });
      }
    } catch (error) {
      _fail(error);
    }
  }

  void _startMfaPolling() {
    _pollTimer?.cancel();
    var attempts = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (timer) async {
      attempts++;
      if (!mounted || attempts > 45) {
        timer.cancel();
        if (mounted && _mfa != null) {
          setState(() => _error = '还没收到验证短信，发出后点「立即验证」');
        }
        return;
      }
      await _verify(manual: false);
    });
  }

  Future<void> _verify({required bool manual}) async {
    if (manual) _setBusy(true);
    try {
      final step = await widget.repository.hongguoPhoneVerify();
      if (!mounted) return;
      if (step.signedIn) {
        _done(step.account);
      } else if (manual) {
        setState(() {
          _error = '还没收到你发的短信，发出后稍等几秒';
          _busy = false;
        });
      }
    } catch (error) {
      _pollTimer?.cancel();
      if (mounted) {
        setState(() {
          _mfa = null;
          _sent = false;
          _error = error.toString();
          _busy = false;
        });
      }
    }
  }

  Future<void> _startQr() async {
    _setBusy(true);
    setState(() => _error = null);
    try {
      final qr = await widget.repository.hongguoQrStart();
      if (!mounted) return;
      setState(() {
        _qr = qr;
        _busy = false;
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (!mounted || _qr == null) return;
        try {
          final step = await widget.repository.hongguoQrPoll(_qr!.loginId);
          if (!mounted) return;
          if (step.signedIn) {
            _done(step.account);
          } else if (step.status == 'expired') {
            _pollTimer?.cancel();
            setState(() {
              _qr = null;
              _error = '二维码已过期，点刷新重新获取';
            });
          }
        } catch (error) {
          _pollTimer?.cancel();
          _fail(error);
        }
      });
    } catch (error) {
      _fail(error);
    }
  }

  void _switchMode(bool qrMode) {
    if (_qrMode == qrMode) return;
    _pollTimer?.cancel();
    setState(() {
      _qrMode = qrMode;
      _error = null;
      _mfa = null;
    });
    if (qrMode && _qr == null) unawaited(_startQr());
  }

  Widget _phonePane() {
    final mfa = _mfa;
    if (mfa != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('红果要求短信验证', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            '用刚才填的手机号，向 '
            '${mfa.mfaNumber} 发送下面这条短信。发出后这里会自动登录。',
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(mfa.mfaContent),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: mfa.mfaContent),
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('短信内容已复制')));
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('复制短信内容'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : () => _verify(manual: true),
                  child: const Text('立即验证'),
                ),
              ),
            ],
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    _pollTimer?.cancel();
                    setState(() {
                      _mfa = null;
                      _sent = false;
                      _code.clear();
                      _error = null;
                    });
                  },
            child: const Text('换个号码 / 重新获取验证码'),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('hongguo-phone'),
          controller: _phone,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: '手机号',
            prefixText: '+86 ',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('hongguo-code'),
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '验证码',
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                onPressed: _busy || _cooldown > 0 ? null : _sendCode,
                child: Text(
                  _cooldown > 0
                      ? '$_cooldown 秒后重发'
                      : _sent
                      ? '重新获取'
                      : '获取验证码',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '验证码由红果发到你的手机，只转交给红果登录，不保存手机号。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy || !_sent ? null : _login,
          child: Text(_busy ? '登录中…' : '登录'),
        ),
      ],
    );
  }

  Widget _qrPane() {
    final qr = _qr;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (qr == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(qr.image, width: 220, height: 220),
          ),
        const SizedBox(height: 12),
        const Text(
          '用另一台已登录红果的手机，打开红果 App「我的 → 右上角扫一扫」，'
          '对准这个二维码扫描并确认。红果不支持识别截图或相册里的二维码；'
          '只有这一台手机时请用手机号登录。',
          textAlign: TextAlign.center,
        ),
        TextButton.icon(
          onPressed: _busy ? null : _startQr,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('刷新二维码'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('登录红果账号'),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '登录后同步观看记录、收藏和预约，追剧与播放进度也会写回红果。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                ChoiceChip(
                  key: const ValueKey('hongguo-login-phone-tab'),
                  label: const Text('手机号登录'),
                  selected: !_qrMode,
                  onSelected: (_) => _switchMode(false),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  key: const ValueKey('hongguo-login-qr-tab'),
                  label: const Text('扫码登录'),
                  selected: _qrMode,
                  onSelected: (_) => _switchMode(true),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            _qrMode ? _qrPane() : _phonePane(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
    ],
  );
}
