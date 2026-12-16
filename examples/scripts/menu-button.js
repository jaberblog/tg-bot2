// اکشن سفارشی دکمه منو — رویداد: onButtonAction
// در ویرایشگر منو، اکشن دکمه را «اجرای اسکریپت JS» کنید و این اسکریپت را انتخاب کنید.
onButtonAction(function (event) {
  var user = getUserData(event.chatId);
  var name = user && user.firstName ? user.firstName : 'دوست عزیز';
  sendMessage(event.chatId, name + '، دکمه «' + event.title + '» را زدید.');
  // showMenu(event.chatId, null); // بازگشت به منوی اصلی
  // startForm(event.chatId, 'form_sample'); // شروع فرم نمونه
});
