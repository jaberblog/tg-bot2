// پاسخ به «سلام» — رویداد: onMessage
onMessage(function (event) {
  if (event.text && event.text.indexOf('سلام') >= 0) {
    sendMessage(event.chatId, 'سلام از JS! 👋');
    log('به کاربر ' + event.chatId + ' جواب سلام داده شد.');
  }
});
