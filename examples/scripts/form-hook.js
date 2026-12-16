// شمارش فرم‌های تکمیل‌شده و پیام تشکر — رویداد: onFormSubmit
onFormSubmit(function (event) {
  var count = (storage.get('submissions') || 0) + 1;
  storage.set('submissions', count);
  log('فرم ' + event.formId + ' تکمیل شد. مجموع: ' + count);
  sendMessage(event.chatId, 'درخواست‌تان رسید، به‌زودی تماس می‌گیریم. 🙏');
});
