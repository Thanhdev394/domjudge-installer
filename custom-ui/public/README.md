# custom-ui/public — tài nguyên tĩnh của giao diện LCOJ

Thư mục này được bind-mount vào:

```
/opt/domjudge/domserver/webapp/public
```

Sau khi chạy `setup.ps1`, nơi đây chứa bản sao đầy đủ `public/` của DOMjudge:
CSS/JS/ảnh/font, `index.php` (front controller của Symfony), `bundles/`…

## Cách "skin" LCOJ mà không phải sửa file của DOMjudge

DOMjudge tự chèn **mọi** file trong `css/custom/` và `js/custom/` vào mọi
trang (hàm Twig `customAssetFiles`). Vì thế:

```
public/
├── css/custom/lcoj-theme.css   <-- SỬA FILE NÀY để đổi màu sắc, font, logo
├── js/custom/                  <-- thêm file .js tuỳ biến nếu cần
└── images/                     <-- đặt logo: lcoj-logo.svg, favicon...
```

Ví dụ nhanh — đổi màu chủ đạo:

```css
/* css/custom/lcoj-theme.css */
:root { --lcoj-primary: #d6336c; }
```

Lưu ý: file gốc `style_domjudge.css` / `style_jury.css` / `style_login.css`
là của DOMjudge — nên hạn chế sửa trực tiếp để dễ nâng cấp sau này; các
custom asset ở trên được nạp **sau** nên sẽ ghi đè được.

## Hai file không nên đụng vào

* `index.php` — front controller, gắn với phiên bản DOMjudge đang chạy.
* `bundles/` — asset do Symfony/Composer sinh ra khi container khởi động.

Nếu bạn xoá nhầm, chạy `setup.ps1 -Force` để chép lại bản gốc từ container.
