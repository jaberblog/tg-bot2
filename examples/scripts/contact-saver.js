// وقتی کاربر شماره‌اش را به اشتراک گذاشت — رویداد: onContact
onContact(function (event) {
  if (event.contact && event.contact.isOwn) {
    setUserData(event.chatId, 'phone_shared_at', new Date().toISOString());
    sendMessage(event.chatId, 'ممنون! شماره‌تان ثبت شد ✅');
  }
});
