# custom-ui/templates — giao diện LCOJ

Thư mục này được bind-mount vào:

```
/opt/domjudge/domserver/webapp/templates
```

Nội dung bên trong là **bản sao đầy đủ** giao diện Twig gốc của DOMjudge
(`base.html.twig`, `jury/`, `public/`, `team/`, `partials/`, `security/`,
`bundles/`, `form_theme.html.twig`…). Script `setup.ps1` đã dùng `docker cp`
để chép từ container ra đây ở lần cài đặt đầu tiên — vì vậy sau khi chạy
setup, bạn cứ sửa trực tiếp các file `.twig` trong thư mục này.

## Sửa gì ở đâu?

| Muốn thay đổi                              | File / thư mục |
| ------------------------------------------ | -------------- |
| Khung trang, thẻ `<head>`, thêm CSS/JS      | `base.html.twig` |
| Trang đăng nhập                            | `security/` |
| Trang chủ / scoreboard công khai           | `public/` |
| Trang của đội (team)                       | `team/` |
| Trang của ban giám khảo (jury)             | `jury/` |
| Menu, header, footer dùng chung            | `partials/` |
| Màu sắc, font, logo                        | `../public/` (xem `public/css/custom/`) |

## Mẹo: ít phải sửa template nhất

DOMjudge tự động nạp mọi file trong `public/css/custom/*.css` và
`public/js/custom/*.js`, nên **phần lớn việc "đổi giao diện LCOJ" chỉ cần
sửa `custom-ui/public/css/custom/lcoj-theme.css`** — không cần chạm vào
template. Chỉ khi cần đổi bố cục/menu mới phải sửa `.twig`.

Muốn thêm logo vào thanh điều hướng thì mở `base.html.twig`, tìm dòng
`<title>…</title>` và thêm ảnh của bạn (`public/images/`) vào block
`{% block menu %}` của từng layout, hoặc thêm bằng CSS:

```css
.navbar-brand::before {
    content: "";
    display: inline-block;
    width: 32px;
    height: 32px;
    margin-right: .5rem;
    vertical-align: middle;
    background: url("/images/lcoj-logo.svg") no-repeat center / contain;
}
```

## Quan trọng

1. **Thư mục này phải có nội dung trước khi `docker compose up`.** Nếu nó
   rỗng, container sẽ không có template nào và trang web sẽ trắng.
   Chạy `setup.ps1` hoặc sao lưu/khôi phục từ Git trước khi bật container.
2. Không có bind mount nào cho `templates/` lúc `setup.ps1` bước 1 chạy
   (để lấy được bản gốc từ image), vì vậy đừng xoá trắng thư mục này rồi
   `up` lại — hãy chạy `setup.ps1 -Force` để chép lại từ container.
3. `APP_ENV=dev` trong `docker-compose.yml` giúp Twig không cache, sửa file
   là F5 thấy ngay. Khi đóng gói đi thi nên chuyển sang `prod` cho nhanh.
