// خططلي — إعدادات السيرفر (الترتيب العالمي)
// املأ القيمتين من Supabase ← Project Settings ← API، وسيبهم فاضيين لو مش عايز الترتيب العالمي.
// المفتاح هنا هو المفتاح العام (Publishable key، بيبدأ بـ sb_publishable_ أو anon القديم) وده مخصص يتحط في الموقع.
// ممنوع تحط هنا المفتاح السري (sb_secret_ أو service_role) أبداً.
window.RANK_CONFIG = {
  url: '',   // مثال: 'https://abcdefghijkl.supabase.co'
  key: ''    // مثال: 'eyJhbGciOi...'
};
