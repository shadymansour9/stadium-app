// Push notifications while the site is closed or in the background.
// Firebase Cloud Messaging shows the notification itself (the server sends a
// "notification" payload); a tap opens the app (webpush.fcmOptions.link).
importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyCTrj_Iw9XIgpZlakYq7WYMb854TadY1a0',
  appId: '1:252689987865:web:f23659e8d126009249ad88',
  messagingSenderId: '252689987865',
  projectId: 'stadium-d5b5f',
  authDomain: 'stadium-d5b5f.firebaseapp.com',
  storageBucket: 'stadium-d5b5f.firebasestorage.app',
});

firebase.messaging();
