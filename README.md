# מעקב השאלות: התקנה

האתר הוא קובץ אחד (`index.html`) שמתארחים ב-GitHub Pages. הנתונים, המשתמשים וההרשאות נמצאים ב-Supabase.

## 1. Supabase (חינמי)
1. היכנס ל-supabase.com ← New project (בחר אזור קרוב, למשל Frankfurt). שמור את סיסמת בסיס הנתונים.
2. **Authentication ← Sign In / Providers ← Email**: כבה **Confirm email** (חובה, אחרת הרשמה לא תעבוד).
3. **SQL Editor ← New query**: הדבק את כל `setup.sql` ולחץ Run.
4. **Project Settings ← API**: העתק את **Project URL** ואת המפתח הציבורי (anon / publishable). לא להעתיק את service_role.

## 2. הגדרת האתר
פתח את `index.html` בעורך טקסט, ובראש הסקריפט תחת `APP_CONFIG` הדבק את `supabaseUrl` ו-`supabaseKey`.

## 3. GitHub Pages
1. ריפו חדש (Public), Add file ← Upload files, העלה את `index.html`.
2. Settings ← Pages ← Deploy from a branch ← main ← Save. אחרי דקה מקבלים כתובת.
3. בטלפון: פתח את הכתובת ← "הוספה למסך הבית".

## 4. המנהל
הירשם באתר ("עובד חדש? הרשמה"). כל הרשמה נכנסת כ"ממתין". כדי להפוך את עצמך למנהל, הרץ פעם אחת ב-SQL Editor (החלף את שם המשתמש):
`update public.profiles set role = 'admin', status = 'active', perm_docs = true where username = 'השם-שלך';`
(בעבר המשתמש הראשון הפך אוטומטית למנהל. זה בוטל מטעמי אבטחה.)

## 5. עובדים
העובד פותח את הכתובת ונרשם (שם, שם משתמש, סיסמה). הוא ממתין לאישור. אתה נכנס ל-ניהול ← עובדים והרשאות, מאשר וקובע הרשאות. איפוס סיסמה לעובד: Supabase ← Authentication ← Users.

## 6. סריקת מסמכים (אופציונלי, בתשלום לפי שימוש)
בלי זה אפשר להדביק רשימה במסך הסריקה.
1. מפתח API מ-console.anthropic.com.
2. התקן Supabase CLI, והרץ בתיקייה שמכילה את `supabase/functions/scan/index.ts`:
   `supabase login`, `supabase link --project-ref <ref>`, `supabase secrets set ANTHROPIC_API_KEY=<המפתח>`, `supabase functions deploy scan`
3. ב-`APP_CONFIG` הגדר `scanUrl` ל-`https://<ref>.supabase.co/functions/v1/scan`.

## אבטחה
- ההרשאות נאכפות בבסיס הנתונים (RLS), גם אם מישהו עוקף את האתר.
- המפתח הציבורי בקובץ מיועד להיות גלוי. אל תשים בו service_role.
- הרשמה פתוחה לכל מי שמכיר את הכתובת, אבל בלי אישור שלך אין גישה לנתונים.
- ה-API מחזיר עד 1000 לקוחות בבקשה; האתר מבקש עד 5000, אז אם יש יותר מ-1000 העלה ב-Settings ← API ← Max rows.
- גבה מדי פעם: ניהול ← הורדת גיבוי.
