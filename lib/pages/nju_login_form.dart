import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

enum NjuLoginFormType { password, verificationCode, unavailable }

class NjuLoginForm {
  const NjuLoginForm(this._controller);

  final WebViewController _controller;

  static bool isAuthenticationPage(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'authserver.nju.edu.cn' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        uri.path == '/authserver/login';
  }

  Future<NjuLoginFormType> detect() async {
    final mode = await _run('''
  if (visible(root.querySelector('input#password[type="password"]'))) {
    return 'password';
  }
  if (smsField('input#username') && smsField('input#dynamicCode')) {
    return 'verificationCode';
  }
''');
    return switch (mode) {
      'password' => NjuLoginFormType.password,
      'verificationCode' => NjuLoginFormType.verificationCode,
      _ => NjuLoginFormType.unavailable,
    };
  }

  Future<bool> prepareVerificationCode({
    required String username,
    required bool requestCode,
  }) async {
    final requested = await _run('''
  const account = smsField('input#username');
  if (!account || account.disabled || account.readOnly) return 'unavailable';
  const username = ${jsonEncode(username)};
  const shouldRequest = $requestCode;
  if (!account.value && username) setValue(account, username);
  if (!shouldRequest || !username || account.value !== username) return 'ready';
  const request = smsField('a.get-code:not(.get-code-tip)');
  if (!request || smsField('.get-code-tip')) return 'ready';
  request.click();
  return 'requested';
''');
    return requested == 'requested';
  }

  Future<bool> isVerificationCodeSent() async =>
      await _run(
          "return smsField('.get-code-tip') ? 'sent' : 'unavailable';") ==
      'sent';

  Future<bool> submitVerificationCode(String code) async {
    final result = await _run('''
  const account = smsField('input#username');
  const input = smsField('input#dynamicCode');
  const submit = smsField('#login_submit');
  if (!account || !account.value || !input || input.disabled || input.readOnly || !submit) {
    return 'unavailable';
  }
  setValue(input, ${jsonEncode(code)});
  submit.click();
  return 'submitted';
''');
    return result == 'submitted';
  }

  Future<String> _run(String action) async {
    final result = await _controller.runJavaScriptReturningResult('''
(() => {
  if (location.origin !== 'https://authserver.nju.edu.cn' ||
      location.pathname !== '/authserver/login') return 'unavailable';
  const root = document.querySelector('#loginViewDiv');
  if (!root) return 'unavailable';
  const smsForm = root.querySelector('form#phoneFromId');
  const visible = (element) => element && element.getClientRects().length > 0 &&
    getComputedStyle(element).visibility === 'visible';
  const smsField = (selector) => {
    const element = smsForm?.querySelector(selector);
    return visible(element) ? element : null;
  };
  const setValue = (field, value) => {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    setter.call(field, value);
    field.dispatchEvent(new Event('input', {bubbles: true}));
    field.dispatchEvent(new Event('change', {bubbles: true}));
  };
  $action
  return 'unavailable';
})();
''');
    return result.toString().replaceAll('"', '').trim();
  }
}
