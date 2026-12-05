; Squirrel-OS/2 — widgets (1.5)
; Included from pm.asm. Original code.
;
; Widgets live inside windows (wm.asm). Each one belongs to a window and
; sits at a place relative to the window's client area; wm_draw draws a
; window's widgets after its client area, and wm_close drops them.
; See documentation/kernel/widgets.md.

WG_MAX          equ 16          ; widgets at most, in all windows

; widget record
WG_USED         equ 0           ; byte: 1 while the widget exists
WG_KIND         equ 1           ; byte: WGK_*
WG_WIN          equ 2           ; byte: the window's id
WG_X            equ 4           ; relative to the client area's top left
WG_Y            equ 8
WG_TEXT         equ 12          ; zero-terminated string
WG_PID          equ 16          ; button: the process its events go to
WG_CODE         equ 20          ; button: the low 24 bits of its event;
                                ; field: the most characters it holds;
                                ; list: how many items;
                                ; group: width in pixels;
                                ; notebook: how many tabs
WG_SEL          equ 24          ; list: the selected item, from 0;
                                ; button: 1 while drawn pressed (2.3-bevel);
                                ; notebook: the current tab, from 0
WG_TOP          equ 28          ; list: the first item shown (2.0.2);
                                ; group / notebook: height in pixels
WG_ROWS         equ 32          ; list: how many rows fit, from the last draw
WG_SIZE         equ 36
; notebook also uses WG_PID as its width in pixels (tabs in WG_TEXT).

WGK_LABEL       equ 1           ; a line of text
WGK_BUTTON      equ 2           ; text in a box; Enter or Space posts an event
WGK_FIELD       equ 3           ; a one-line edit field over a caller's buffer
WGK_LIST        equ 4           ; items in a column, one selected
WGK_CONSOLE     equ 5           ; an 80 x 25 text screen buffer, shown in part
WGK_GROUP       equ 6           ; etched group box with an optional caption
WGK_NOTEBOOK    equ 7           ; Warp-style tab strip + page body (2.6-notebook)

NB_TAB_H        equ (GFX_CELL_H + 2 * TH_BEVEL_W + 4)
NB_TAB_PAD      equ 8           ; pixels beside a tab's label

WK_UP           equ 0x18        ; wg_key codes for the arrow keys (the
WK_DOWN         equ 0x19        ; ASCII control codes CAN and EM)
WK_DEL          equ 0x7F        ; Delete (1.9.2)
WK_LEFT         equ 0x11        ; DC1 / DC2 for the side arrows (2.2-sysmenu)
WK_RIGHT        equ 0x12
WK_HOME         equ 0x01        ; first / last item (desktop key mapping)
WK_END          equ 0x05

MSG_BUTTON      equ 0x42000000  ; 'B' in the top byte, the button's code below
WG_BTN_PAD      equ 2           ; pixels between a button's box and its text
WG_BTN_FILL     equ TH_FACE     ; raised/sunken button face (Warp grey)
WG_WELL_FILL    equ TH_BTN_FACE ; sunken field and list interior
WG_CHROME       equ (2 * WG_BTN_PAD + 2 * TH_BEVEL_W)

; eax = window id, ebx = x, ecx = y (in the client area), esi = text
; -> eax = widget id, or -1 if the window is not open or the table is full.
; The caller redraws.
wg_label:
    push edi
    push edx
    mov dl, WGK_LABEL
    call wg_new
    pop edx
    pop edi
    ret

; eax = window id, ebx = x, ecx = y, esi = text, edx = code
; -> eax = widget id, or -1. Enter or Space, while the button's window has
; the focus, posts MSG_BUTTON | code (low 24 bits) to the process that
; added the button. The caller redraws.
wg_button:
    push edi
    push edx
    push edx
    mov dl, WGK_BUTTON
    call wg_new
    pop edx
    cmp eax, -1
    je .out
    imul edi, eax, WG_SIZE
    add edi, wg_table
    and edx, 0x00FFFFFF
    mov [edi+WG_CODE], edx
    mov dword [edi+WG_SEL], 0   ; not pressed
    mov edx, [proc_cur]
    mov edx, [edx+PCB_PID]
    mov [edi+WG_PID], edx
.out:
    pop edx
    pop edi
    ret

; eax = a button's widget id, ebx = 0 raised / 1 pressed. Sets the pressed
; look only; the caller must redraw (or use wg_pressdraw).
wg_press:
    push edi
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_KIND], WGK_BUTTON
    jne .r
    mov [edi+WG_SEL], ebx
.r:
    pop edi
    ret

; eax = a button's widget id, ebx = 0 raised / 1 pressed: sets the pressed
; look and redraws that button's window only (wm_invalidate + wm_update),
; so the face cannot stick and the rest of the screen does not flicker.
; Prefer this over wg_press.
wg_pressdraw:
    call wg_press
    pushad
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_KIND], WGK_BUTTON
    jne .r
    movzx eax, byte [edi+WG_WIN]
    call wm_invalidate
    call wm_update
.r:
    popad
    ret

; eax = window id, ebx = x, ecx = y, esi = buffer (zero-terminated, room
; for edx characters and the zero), edx = most characters
; -> eax = widget id, or -1. Keys typed while its window has the focus
; edit the buffer in place. The caller redraws.
wg_field:
    push edi
    push edx
    push edx
    mov dl, WGK_FIELD
    call wg_new
    pop edx
    cmp eax, -1
    je .out
    imul edi, eax, WG_SIZE
    add edi, wg_table
    mov [edi+WG_CODE], edx
.out:
    pop edx
    pop edi
    ret

; eax = window id, ebx = x, ecx = y, esi = items (an array of edx
; addresses of zero-terminated strings), edx = how many (at least 1)
; -> eax = widget id, or -1. The first item is selected; WK_DOWN and WK_UP
; move the selection. The caller redraws.
wg_list:
    push edi
    push edx
    push edx
    mov dl, WGK_LIST
    call wg_new
    pop edx
    cmp eax, -1
    je .out
    imul edi, eax, WG_SIZE
    add edi, wg_table
    mov [edi+WG_CODE], edx
    mov dword [edi+WG_SEL], 0
    mov dword [edi+WG_TOP], 0
    mov dword [edi+WG_ROWS], 0
.out:
    pop edx
    pop edi
    ret

; eax = a list's widget id, ebx = a row as drawn (0 = the top row shown)
; -> eax = the item in that row, CF clear; CF set if the row is not shown
; or holds no item. Since 2.0.2 a list scrolls, so row and item differ by
; WG_TOP once it has.
wg_list_item:
    push edi
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp ebx, [edi+WG_ROWS]
    jae .no
    mov eax, [edi+WG_TOP]
    add eax, ebx
    cmp eax, [edi+WG_CODE]
    jae .no
    pop edi
    clc
    ret
.no:
    pop edi
    stc
    ret

; eax = window id, ebx = x, ecx = y, esi = an 80 x 25 text buffer (char,
; attribute words, as at 0xB8000), edx = rows shown -> eax = widget id or
; -1. Shows as many columns as fit, and edx rows: the first ones, or the
; ones that end at the cursor row ([cur]) once it is further down. Takes no
; keys. The caller redraws.
wg_console:
    push edi
    push edx
    push edx
    mov dl, WGK_CONSOLE
    call wg_new
    pop edx
    cmp eax, -1
    je .out
    imul edi, eax, WG_SIZE
    add edi, wg_table
    mov [edi+WG_CODE], edx
.out:
    pop edx
    pop edi
    ret

; eax = window id, ebx = x, ecx = y, esi = caption (may be empty),
; edx = width, edi = height -> eax = widget id, or -1. An etched frame;
; the caption sits on the top edge. Takes no keys. The caller redraws.
wg_group:
    push ebp
    push edx
    push edi                    ; height
    mov ebp, edi
    mov dl, WGK_GROUP
    call wg_new
    pop edi
    pop edx
    cmp eax, -1
    je .out
    push edi
    imul edi, eax, WG_SIZE
    add edi, wg_table
    mov [edi+WG_CODE], edx      ; width
    mov [edi+WG_TOP], ebp       ; height
    pop edi
.out:
    pop ebp
    ret

; eax = window id, ebx = x, ecx = y, esi = tab label pointers (edx of
; them), edx = how many tabs (at least 1), edi = width, ebp = height
; -> eax = widget id, or -1. A Warp-style notebook: tab strip on top,
; page body below showing the selected tab's label. Left/Right or a
; click on a tab (wg_nbclick) switches pages. The caller redraws.
wg_notebook:
    push ebx
    push ecx
    push esi
    push edx                    ; n
    push edi                    ; width
    push ebp                    ; height
    mov dl, WGK_NOTEBOOK
    call wg_new
    pop ebp                     ; height
    pop edi                     ; width
    pop edx                     ; n
    cmp eax, -1
    je .out
    push eax
    imul eax, WG_SIZE
    add eax, wg_table
    mov [eax+WG_CODE], edx
    mov dword [eax+WG_SEL], 0
    mov [eax+WG_PID], edi
    mov [eax+WG_TOP], ebp
    pop eax
.out:
    pop esi
    pop ecx
    pop ebx
    ret

; Reusable pop-up menu (roadmap name wg_menu; same as wm_popup).
wg_menu:
    jmp wm_popup

; eax = notebook id, ebx = tab index: selects that tab if in range.
wg_nbsel:
    push edi
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_KIND], WGK_NOTEBOOK
    jne .r
    cmp ebx, [edi+WG_CODE]
    jae .r
    mov [edi+WG_SEL], ebx
.r:
    pop edi
    ret

; eax = notebook id, ebx = x, ecx = y relative to the widget's top left
; -> CF clear if a tab was hit and selected; CF set otherwise.
wg_nbclick:
    pushad
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_KIND], WGK_NOTEBOOK
    jne .miss
    test ecx, ecx
    js .miss
    cmp ecx, NB_TAB_H
    jae .miss
    test ebx, ebx
    js .miss
    cmp ebx, [edi+WG_PID]
    jae .miss
    xor ebp, ebp                ; tab index
    xor edx, edx                ; running left edge
.scan:
    cmp ebp, [edi+WG_CODE]
    jae .miss
    push ebx
    push edx
    mov esi, [edi+WG_TEXT]
    mov esi, [esi+ebp*4]
    mov ecx, FONT_9
    call gfx_strwidth_p
    add eax, NB_TAB_PAD
    pop edx
    pop ebx
    mov ecx, edx
    add ecx, eax                ; right edge of this tab
    cmp ebx, edx
    jb .next
    cmp ebx, ecx
    jae .next
    mov [edi+WG_SEL], ebp
    popad
    clc
    ret
.next:
    mov edx, ecx
    inc ebp
    jmp .scan
.miss:
    popad
    stc
    ret

; eax = a list's widget id -> eax = its selected item, from 0
wg_selected:
    imul eax, WG_SIZE
    mov eax, [wg_table+eax+WG_SEL]
    ret

; eax = a list's widget id, ebx = item index: sets the selection if in range
wg_setsel:
    push edi
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp ebx, [edi+WG_CODE]
    jae .r
    mov [edi+WG_SEL], ebx
.r:
    pop edi
    ret

; al = kind -> ZF set if the kind takes keys and hits (button, field,
; list, notebook). Labels, consoles and groups never do.
wg_takes:
    cmp al, WGK_BUTTON
    je .yes
    cmp al, WGK_FIELD
    je .yes
    cmp al, WGK_LIST
    je .yes
    cmp al, WGK_NOTEBOOK
    je .yes
    mov al, 1
    test al, al                 ; ZF clear
    ret
.yes:
    xor al, al                  ; ZF set
    ret

; edi = widget record -> eax = its id (index in wg_table)
wg_idof:
    push edx
    push ecx
    mov eax, edi
    sub eax, wg_table
    xor edx, edx
    mov ecx, WG_SIZE
    div ecx
    pop ecx
    pop edx
    ret

; eax = widget id: gives it the focus if it takes keys. Groups, labels and
; consoles are refused (CF set). CF clear on success.
wg_setfocus:
    pushad
    cmp eax, WG_MAX
    jae .bad
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_USED], 0
    je .bad
    mov al, [edi+WG_KIND]
    call wg_takes
    jnz .bad
    call wg_idof
    mov [wg_cur], eax
    popad
    clc
    ret
.bad:
    popad
    stc
    ret

; Tab among the focused window's widgets that take keys. Groups, labels
; and consoles are skipped. -> CF clear if focus moved.
wg_tab:
    pushad
    call wm_focus
    cmp eax, -1
    je .no
    mov ebp, eax                ; window id
    mov ebx, [wg_cur]           ; start after the current focus
    cmp ebx, WG_MAX
    jae .wrap
    imul edi, ebx, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_USED], 0
    je .wrap
    movzx eax, byte [edi+WG_WIN]
    cmp eax, ebp
    jne .wrap
    inc ebx
    jmp .go
.wrap:
    xor ebx, ebx
.go:
    mov ecx, WG_MAX
.w:
    cmp ebx, WG_MAX
    jb .ok
    xor ebx, ebx
.ok:
    imul edi, ebx, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_USED], 0
    je .n
    movzx eax, byte [edi+WG_WIN]
    cmp eax, ebp
    jne .n
    mov al, [edi+WG_KIND]
    call wg_takes
    jnz .n
    mov [wg_cur], ebx
    popad
    clc
    ret
.n:
    inc ebx
    loop .w
.no:
    popad
    stc
    ret

; eax = window id, ebx = x, ecx = y in the client area -> eax = the
; interactive widget under that point, or -1. Groups, labels and consoles
; are never hit (a group is a frame only).
wg_hit:
    pushad
    mov ebp, eax                ; window
    mov dword [wg_hitid], -1
    mov edi, wg_table
    xor esi, esi                ; index
.w:
    cmp byte [edi+WG_USED], 0
    je .n
    movzx eax, byte [edi+WG_WIN]
    cmp eax, ebp
    jne .n
    mov al, [edi+WG_KIND]
    call wg_takes
    jnz .n
    cmp ebx, [edi+WG_X]
    jl .n
    cmp ecx, [edi+WG_Y]
    jl .n
    call wg_box                 ; -> [wg_boxw], [wg_boxh]
    mov eax, [edi+WG_X]
    add eax, [wg_boxw]
    cmp ebx, eax
    jge .n
    mov eax, [edi+WG_Y]
    add eax, [wg_boxh]
    cmp ecx, eax
    jge .n
    mov [wg_hitid], esi         ; last match wins (later in draw order)
.n:
    add edi, WG_SIZE
    inc esi
    cmp esi, WG_MAX
    jb .w
    popad
    mov eax, [wg_hitid]
    ret

; edi = widget record -> [wg_boxw] / [wg_boxh] = its box size (chrome in).
; Groups are not queried.
wg_box:
    pushad
    cmp byte [edi+WG_KIND], WGK_LIST
    je .list
    cmp byte [edi+WG_KIND], WGK_FIELD
    je .field
    cmp byte [edi+WG_KIND], WGK_NOTEBOOK
    je .notebook
    mov esi, [edi+WG_TEXT]
    mov ecx, FONT_9
    call gfx_strwidth_p
    add eax, WG_CHROME
    mov [wg_boxw], eax
    mov dword [wg_boxh], GFX_CELL_H + WG_CHROME
    jmp .out
.field:
    mov eax, [edi+WG_CODE]
    imul eax, GFX_CELL_W
    add eax, WG_CHROME
    mov [wg_boxw], eax
    mov dword [wg_boxh], GFX_CELL_H + WG_CHROME
    jmp .out
.notebook:
    mov eax, [edi+WG_PID]
    mov [wg_boxw], eax
    mov eax, [edi+WG_TOP]
    mov [wg_boxh], eax
    jmp .out
.list:
    xor edx, edx
    mov ebp, [edi+WG_CODE]
    mov esi, [edi+WG_TEXT]
.lw:
    test ebp, ebp
    jz .lwd
    push esi
    mov esi, [esi]
    call strlen
    pop esi
    cmp eax, edx
    jbe .lws
    mov edx, eax
.lws:
    add esi, 4
    dec ebp
    jmp .lw
.lwd:
    imul edx, GFX_CELL_W
    add edx, WG_CHROME
    mov [wg_boxw], edx
    mov eax, [edi+WG_ROWS]
    test eax, eax
    jnz .lrows
    mov eax, [edi+WG_CODE]
.lrows:
    imul eax, GFX_CELL_H
    add eax, WG_CHROME
    mov [wg_boxh], eax
.out:
    popad
    ret

; al = ASCII of a key (8 for Backspace, WK_UP and WK_DOWN for the arrows,
; 9 for Tab) -> CF clear if a widget used it, CF set if not (the caller
; can use it itself). The key goes to the focused widget of the focused
; window if that widget takes keys; else the first that does. Groups,
; labels and consoles never take keys or the focus. Tab cycles among the
; widgets that take keys.
;   button: Enter (10 or 13) or Space posts its event;
;   field:  a printable character is appended if there is room (a key
;           that does not fit is still used), Backspace deletes the last;
;   list:   WK_DOWN and WK_UP move the selection, stopping at the ends.
wg_key:
    pushad
    mov dl, al
    cmp dl, 9                   ; Tab: cycle focus, skip groups
    je .tab
    call wm_focus
    cmp eax, -1
    je .no
    mov ebp, eax                ; window id
    mov eax, [wg_cur]
    cmp eax, WG_MAX
    jae .first
    imul edi, eax, WG_SIZE
    add edi, wg_table
    cmp byte [edi+WG_USED], 0
    je .first
    movzx eax, byte [edi+WG_WIN]
    cmp eax, ebp
    jne .first
    mov al, [edi+WG_KIND]
    call wg_takes
    jnz .first
    jmp .have
.first:
    mov edi, wg_table
    mov ecx, WG_MAX
.w:
    cmp byte [edi+WG_USED], 0
    je .n
    movzx eax, byte [edi+WG_WIN]
    cmp eax, ebp
    jne .n
    mov al, [edi+WG_KIND]
    call wg_takes
    jnz .n
    call wg_idof
    mov [wg_cur], eax
    jmp .have
.n:
    add edi, WG_SIZE
    loop .w
.no:
    popad
    stc
    ret
.tab:
    call wg_tab
    jc .no
    popad
    clc
    ret
.have:
    cmp byte [edi+WG_KIND], WGK_BUTTON
    je .button
    cmp byte [edi+WG_KIND], WGK_FIELD
    je .field
    cmp byte [edi+WG_KIND], WGK_LIST
    je .list
    cmp byte [edi+WG_KIND], WGK_NOTEBOOK
    je .notebook
    jmp .no
.notebook:
    cmp dl, WK_LEFT
    je .nbprev
    cmp dl, WK_RIGHT
    je .nbnext
    jmp .no
.nbprev:
    mov eax, [edi+WG_SEL]
    test eax, eax
    jz .used
    dec eax
    mov [edi+WG_SEL], eax
    jmp .used
.nbnext:
    mov eax, [edi+WG_SEL]
    inc eax
    cmp eax, [edi+WG_CODE]
    jae .used
    mov [edi+WG_SEL], eax
    jmp .used
.button:
    cmp dl, 10
    je .post
    cmp dl, 13
    je .post
    cmp dl, ' '
    jne .no
.post:
    mov ebx, [edi+WG_PID]
    mov ecx, [edi+WG_CODE]
    or ecx, MSG_BUTTON
    pushfd
    cli                         ; the keyboard IRQ posts to queues too
    call msg_put                ; a full queue drops the event
    popfd
.used:
    popad
    clc
    ret
.field:
    cmp dl, WK_COPY             ; the clipboard keys (2.3-clipboard)
    je .clip
    cmp dl, WK_PASTE
    je .clip
    cmp dl, WK_CUT
    je .clip
    mov esi, [edi+WG_TEXT]
    call strlen                 ; eax = characters now
    cmp dl, 8
    je .bs
    cmp dl, ' '
    jb .no
    cmp dl, 0x7E
    ja .no
    cmp eax, [edi+WG_CODE]
    jae .used                   ; full
    mov [esi+eax], dl
    mov byte [esi+eax+1], 0
    jmp .used
.bs:
    test eax, eax
    jz .used
    mov byte [esi+eax-1], 0
    jmp .used
.clip:
    call clip_field
    jmp .used
.list:
    mov eax, [edi+WG_SEL]
    cmp dl, WK_DOWN
    je .down
    cmp dl, WK_UP
    jne .no
    test eax, eax
    jz .used                    ; at the top already
    dec eax
    jmp .sel
.down:
    inc eax
    cmp eax, [edi+WG_CODE]
    jae .used                   ; at the bottom already
.sel:
    mov [edi+WG_SEL], eax
    jmp .used

; dl = kind, eax = window id, ebx = x, ecx = y, esi = text -> eax = id or -1
wg_new:
    push ebp
    push edi
    call wm_record              ; the window must be open
    jc .bad
    mov edi, wg_table
    xor ebp, ebp
.find:
    cmp byte [edi+WG_USED], 0
    je .got
    add edi, WG_SIZE
    inc ebp
    cmp ebp, WG_MAX
    jb .find
.bad:
    mov eax, -1
    jmp .out
.got:
    mov byte [edi+WG_USED], 1
    mov [edi+WG_KIND], dl
    mov [edi+WG_WIN], al
    mov [edi+WG_X], ebx
    mov [edi+WG_Y], ecx
    mov [edi+WG_TEXT], esi
    mov eax, ebp
.out:
    pop edi
    pop ebp
    ret

; eax = window id: removes all of its widgets.
wg_drop:
    pushad
    mov edi, wg_table
    mov ecx, WG_MAX
    xor ebp, ebp
.w:
    cmp byte [edi+WG_USED], 0
    je .n
    cmp [edi+WG_WIN], al
    jne .n
    mov byte [edi+WG_USED], 0
    cmp [wg_cur], ebp           ; dropped the focused widget
    jne .n
    mov dword [wg_cur], -1
.n:
    add edi, WG_SIZE
    inc ebp
    loop .w
    popad
    ret

; edi = notebook widget; eax, ebx = its top left on the screen;
; ecx = width available (already clipped). Paints the tab strip and the
; sunken page body with the selected tab's label.
wg_nb_paint:
    pushad
    mov [wg_nb_x], eax
    mov [wg_nb_y], ebx
    mov edx, [edi+WG_PID]
    cmp edx, ecx
    jbe .wok
    mov edx, ecx
.wok:
    mov [wg_nb_w], edx
    mov eax, [edi+WG_TOP]
    mov [wg_nb_h], eax
    cmp edx, 2 * TH_BEVEL_W + 16
    jl .r
    cmp eax, NB_TAB_H + 2 * TH_BEVEL_W + GFX_CELL_H
    jl .r
    ; page body
    mov eax, [wg_nb_x]
    mov ebx, [wg_nb_y]
    add ebx, NB_TAB_H
    mov ecx, [wg_nb_w]
    mov edx, [wg_nb_h]
    sub edx, NB_TAB_H
    mov byte [gfx_colour], WG_WELL_FILL
    call gfx_fillrect
    mov esi, TH_BEVEL_SUNKEN
    call gfx_bevel
    mov esi, [edi+WG_TEXT]
    mov ebp, [edi+WG_SEL]
    mov esi, [esi+ebp*4]
    add eax, TH_BEVEL_W + WG_BTN_PAD
    add ebx, TH_BEVEL_W + WG_BTN_PAD
    mov ecx, [wg_nb_w]
    sub ecx, 2 * (TH_BEVEL_W + WG_BTN_PAD)
    jle .page
    mov byte [gfx_colour], TH_TEXT
    mov byte [gfx_bg], WG_WELL_FILL
    call wm_drawtitle
.page:
    mov dword [wg_nb_ox], 0
    xor ebp, ebp
.tab:
    cmp ebp, [edi+WG_CODE]
    jae .r
    mov esi, [edi+WG_TEXT]
    mov esi, [esi+ebp*4]
    push ebp
    push esi
    mov ecx, FONT_9
    call gfx_strwidth_p
    add eax, NB_TAB_PAD
    mov [wg_nb_tw], eax
    pop esi
    pop ebp
    mov eax, [wg_nb_x]
    add eax, [wg_nb_ox]
    mov ebx, [wg_nb_y]
    mov ecx, [wg_nb_tw]
    mov edx, NB_TAB_H
    mov byte [gfx_colour], TH_FACE
    cmp ebp, [edi+WG_SEL]
    je .fill
    mov byte [gfx_colour], TH_TITLE_IDLE
.fill:
    call gfx_fillrect
    push esi
    mov esi, TH_BEVEL_RAISED
    cmp ebp, [edi+WG_SEL]
    je .bev
    mov esi, TH_BEVEL_SUNKEN
.bev:
    call gfx_bevel
    pop esi
    push eax
    push ebx
    push ecx
    add eax, TH_BEVEL_W + 2
    add ebx, TH_BEVEL_W + 1
    sub ecx, 2 * TH_BEVEL_W + 4
    jle .lbl
    mov byte [gfx_colour], TH_TEXT
    mov byte [gfx_bg], TH_FACE
    cmp ebp, [edi+WG_SEL]
    je .ink
    mov byte [gfx_bg], TH_TITLE_IDLE
.ink:
    call wm_drawtitle
.lbl:
    pop ecx
    pop ebx
    pop eax
    mov edx, [wg_nb_tw]
    add [wg_nb_ox], edx
    inc ebp
    jmp .tab
.r:
    popad
    ret

; edi = window record, eax/ebx = its client area's top left, ecx/edx = its
; width and height: draws the window's widgets, each cut to the client area
; (a widget whose text row does not fit is not drawn).
wg_drawall:
    pushad
    mov [wg_cx], eax
    mov [wg_cy], ebx
    mov [wg_cw], ecx
    mov [wg_ch], edx
    mov eax, edi                ; the window's id
    sub eax, wm_table
    xor edx, edx
    mov ecx, WIN_SIZE
    div ecx
    mov edi, wg_table
    mov ebp, WG_MAX
.w:
    cmp byte [edi+WG_USED], 0
    je .n
    cmp [edi+WG_WIN], al
    jne .n
    call wg_draw
.n:
    add edi, WG_SIZE
    dec ebp
    jnz .w
    popad
    ret

; edi = widget record; the client area in wg_cx/cy/cw/ch.
wg_draw:
    pushad
    mov eax, [edi+WG_Y]
    add eax, GFX_CELL_H
    cmp eax, [wg_ch]
    jg .out                     ; below the client area
    mov ecx, [wg_cw]
    sub ecx, [edi+WG_X]
    jle .out                    ; right of it
    mov eax, [wg_cx]
    add eax, [edi+WG_X]
    mov ebx, [wg_cy]
    add ebx, [edi+WG_Y]
    mov esi, [edi+WG_TEXT]
    cmp byte [edi+WG_KIND], WGK_BUTTON
    je .button
    cmp byte [edi+WG_KIND], WGK_FIELD
    je .field
    cmp byte [edi+WG_KIND], WGK_LIST
    je .list
    cmp byte [edi+WG_KIND], WGK_CONSOLE
    je .console
    cmp byte [edi+WG_KIND], WGK_GROUP
    je .group
    cmp byte [edi+WG_KIND], WGK_NOTEBOOK
    je .notebook
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WM_CLIENT
    call wm_drawtitle           ; as many characters as fit
.out:
    popad
    ret
.notebook:                      ; tab strip + sunken page body (2.6-notebook)
    call wg_nb_paint
    jmp .out
.group:                         ; etched frame; caption on the top edge
    mov edx, [edi+WG_Y]
    add edx, [edi+WG_TOP]
    cmp edx, [wg_ch]
    jg .out
    mov edx, [edi+WG_CODE]      ; width
    cmp edx, ecx
    jle .gfit
    mov edx, ecx
.gfit:
    mov ecx, edx
    mov edx, [edi+WG_TOP]
    cmp ecx, 2 * TH_BEVEL_W + 8
    jl .out
    cmp edx, 2 * TH_BEVEL_W + 4
    jl .out
    mov esi, TH_BEVEL_ETCHED
    call gfx_bevel
    mov esi, [edi+WG_TEXT]
    cmp byte [esi], 0
    je .out
    push eax                    ; x
    push ebx                    ; y
    push ecx                    ; w
    mov ecx, FONT_9
    call gfx_strwidth_p         ; eax = caption width
    add eax, 4                  ; pad beside the letters
    pop ecx
    mov edx, eax                ; strip width
    cmp edx, ecx
    jb .gcapw
    lea edx, [ecx-4]
    cmp edx, 4
    jle .gcapdone
.gcapw:
    pop ebx
    pop eax
    push eax
    add eax, 4
    mov byte [gfx_colour], WM_CLIENT
    mov ecx, edx
    mov edx, TH_BEVEL_W         ; cover the top etched rings under the text
    call gfx_fillrect
    pop eax
    add eax, 6
    mov esi, [edi+WG_TEXT]
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WM_CLIENT
    call wm_drawtitle
    jmp .out
.gcapdone:
    pop ebx
    pop eax
    jmp .out
.console:                       ; rows of the buffer, cut to the client area
    mov edx, [edi+WG_CODE]
    imul edx, GFX_CELL_H
    add edx, [edi+WG_Y]
    cmp edx, [wg_ch]
    jg .out                     ; not all rows fit: not drawn
    mov edx, [cur]              ; the cell the cursor is in (1.6.4)
    lea edx, [esi+edx*2]
    mov [wg_curp], edx
    push eax
    mov eax, [cur]              ; the first row shown
    xor edx, edx
    mov ebp, 80
    div ebp
    sub eax, [edi+WG_CODE]
    inc eax                     ; so that the cursor row is the last one
    jns .first
    xor eax, eax
.first:
    imul eax, 160
    add esi, eax
    pop eax
    mov ebp, [edi+WG_CODE]
.crow:
    push eax
    push ecx
    push esi
.cch:
    cmp ecx, GFX_CELL_W
    jl .crd                     ; no room for another column
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WM_CLIENT
    xor dl, dl
    test byte [esi+1], 0x70     ; a background colour (a status bar)
    setnz dl
    cmp esi, [wg_curp]          ; the cursor's cell
    jne .cinv
    xor dl, 1                   ; is drawn inverted (1.6.4)
.cinv:
    test dl, dl
    jz .cnorm
    mov byte [gfx_colour], WM_CLIENT
    mov byte [gfx_bg], WM_TEXT
.cnorm:
    mov dl, [esi]
    call gfx_drawchar
    add eax, GFX_CELL_W
    sub ecx, GFX_CELL_W
    add esi, 2
    jmp .cch
.crd:
    pop esi
    pop ecx
    pop eax
    add esi, 160
    add ebx, GFX_CELL_H
    dec ebp
    jnz .crow
    jmp .out
.list:                          ; a sunken well as wide as the longest item
    push eax
    xor edx, edx
    mov ebp, [edi+WG_CODE]
.lw:
    test ebp, ebp
    jz .lwd
    push esi
    mov esi, [esi]
    call strlen
    pop esi
    cmp eax, edx
    jbe .lws
    mov edx, eax
.lws:
    add esi, 4
    dec ebp
    jmp .lw
.lwd:
    pop eax
    imul edx, GFX_CELL_W
    add edx, WG_CHROME
    cmp edx, ecx
    jle .lfit
    mov edx, ecx                ; cut at the client area's right edge
.lfit:
    mov ecx, edx
    ; as many rows as fit below WG_Y (2.0.2: before, a list taller than
    ; the client area was not drawn at all), scrolled so that the
    ; selection is one of them
    mov edx, [wg_ch]
    sub edx, [edi+WG_Y]
    sub edx, WG_CHROME
    jle .out
    push eax
    push ecx
    mov eax, edx
    xor edx, edx
    mov ecx, GFX_CELL_H
    div ecx                     ; eax = rows that fit
    pop ecx
    cmp eax, [edi+WG_CODE]
    jbe .lrows
    mov eax, [edi+WG_CODE]
.lrows:
    mov [edi+WG_ROWS], eax
    test eax, eax
    jnz .lshow
    pop eax
    jmp .out
.lshow:
    mov edx, [edi+WG_SEL]
    cmp edx, [edi+WG_TOP]
    jae .ltop1
    mov [edi+WG_TOP], edx       ; selection above the window: scroll up
.ltop1:
    mov edx, [edi+WG_TOP]
    add edx, eax
    cmp [edi+WG_SEL], edx
    jb .ltop2
    mov edx, [edi+WG_SEL]       ; below it: scroll down to it
    sub edx, eax
    inc edx
    mov [edi+WG_TOP], edx
.ltop2:
    mov edx, [edi+WG_CODE]
    sub edx, eax
    cmp [edi+WG_TOP], edx
    jbe .ltop3
    mov [edi+WG_TOP], edx       ; no empty rows at the bottom
.ltop3:
    imul edx, eax, GFX_CELL_H
    add edx, WG_CHROME
    pop eax
    mov byte [gfx_colour], WG_WELL_FILL
    call gfx_fillrect
    mov esi, TH_BEVEL_SUNKEN
    call gfx_bevel
    add eax, TH_BEVEL_W + WG_BTN_PAD
    add ebx, TH_BEVEL_W + WG_BTN_PAD
    sub ecx, 2 * (TH_BEVEL_W + WG_BTN_PAD)
    mov edx, GFX_CELL_H
    mov ebp, [edi+WG_TOP]
.row:
    push eax
    mov eax, [edi+WG_TOP]
    add eax, [edi+WG_ROWS]
    cmp ebp, eax
    pop eax
    jae .out
    mov esi, [edi+WG_TEXT]
    mov esi, [esi+ebp*4]
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WG_WELL_FILL
    cmp ebp, [edi+WG_SEL]
    jne .rowd
    call gfx_fillrect           ; the selected row: a black bar,
    mov byte [gfx_colour], WG_WELL_FILL
    mov byte [gfx_bg], WM_TEXT  ; white text on it
.rowd:
    call wm_drawtext5           ; lists keep the 5 x 7 rows
    add ebx, GFX_CELL_H
    inc ebp
    jmp .row
.field:                         ; a sunken well as wide as its most characters
    push eax
    mov eax, [edi+WG_CODE]
    jmp .boxw
.button:                        ; a raised (or pressed/sunken) face with text
    push eax
    push ecx
    mov ecx, FONT_9
    call gfx_strwidth_p         ; eax = the text's width (2.2-propfont)
    pop ecx
    mov edx, eax
    pop eax
    jmp .boxp
.boxw:
    imul edx, eax, GFX_CELL_W
    pop eax
.boxp:
    add edx, WG_CHROME          ; the box's width
.boxh:
    push edx
    mov edx, [edi+WG_Y]
    add edx, GFX_CELL_H + WG_CHROME
    cmp edx, [wg_ch]
    pop edx
    jg .out
    cmp edx, ecx
    jle .fits
    mov edx, ecx                ; cut at the client area's right edge
.fits:
    mov ecx, edx
    mov edx, GFX_CELL_H + WG_CHROME
    cmp byte [edi+WG_KIND], WGK_FIELD
    je .well
    mov byte [gfx_colour], WG_BTN_FILL
    call gfx_fillrect
    push esi
    mov esi, TH_BEVEL_RAISED
    cmp dword [edi+WG_SEL], 0
    je .bbev
    mov esi, TH_BEVEL_SUNKEN    ; pressed
.bbev:
    call gfx_bevel
    pop esi                     ; the label text
    add eax, TH_BEVEL_W + WG_BTN_PAD
    add ebx, TH_BEVEL_W + WG_BTN_PAD
    cmp dword [edi+WG_SEL], 0
    je .btxt
    inc eax                     ; pressed: the label moves with the face
    inc ebx
.btxt:
    sub ecx, 2 * (TH_BEVEL_W + WG_BTN_PAD)
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WG_BTN_FILL
    call wm_drawtitle
    jmp .out
.well:
    mov byte [gfx_colour], WG_WELL_FILL
    call gfx_fillrect
    push esi
    mov esi, TH_BEVEL_SUNKEN
    call gfx_bevel
    pop esi                     ; the field buffer
    add eax, TH_BEVEL_W + WG_BTN_PAD
    add ebx, TH_BEVEL_W + WG_BTN_PAD
    sub ecx, 2 * (TH_BEVEL_W + WG_BTN_PAD)
    mov byte [gfx_colour], WM_TEXT
    mov byte [gfx_bg], WG_WELL_FILL
    call wm_drawtext5           ; a field's cursor goes by 6 x 8 cells
    push eax                    ; the cursor: an underline in the next cell
    call strlen
    imul edx, eax, GFX_CELL_W
    pop eax
    add eax, edx
    add edx, FONT_W
    cmp edx, ecx
    jg .out                     ; full, or cut off
    add ebx, GFX_CELL_H - 1
    mov ecx, FONT_W
    mov edx, 1
    call gfx_fillrect
    jmp .out

; labeltest: a window with a label; an ink pixel and a background pixel
; of the label read back. Then the window is closed and a new one opened
; in its place: the label must be gone with the old window.
LT_X equ 60
LT_Y equ 40
LT_LX equ 4                     ; the label, in the client area
LT_LY equ (2 + TH_BEVEL_W + WG_BTN_PAD) ; level with text in a box at y = 2
LT_PX equ LT_X + 1 + LT_LX      ; its first glyph's top left on the screen
LT_PY equ LT_Y + 1 + WM_TITLE_H + LT_LY

cmd_labeltest_run:
    call gfx_mode13
    mov esi, lt_fail
    jc .say
    mov byte [gfxt_ok], 1
    call .open
    jc .fail
    mov dl, WM_CLIENT           ; nothing there before the label
    call .probe
    mov eax, [lt_win]
    mov ebx, LT_LX
    mov ecx, LT_LY
    mov esi, lt_text
    call wg_label
    cmp eax, -1
    je .fail
    call wm_redraw
    mov dl, WM_TEXT             ; 'N': ink in the top left corner
    call .probe
    mov eax, LT_PX + 1          ; ... and background next to it
    mov ebx, LT_PY
    call gfx_getpixel
    cmp cl, WM_CLIENT
    jne .fail
    mov eax, [lt_win]           ; a new window in the same slot
    call wm_close
    call .open
    jc .fail
    mov dl, WM_CLIENT           ; has no label
    call .probe
    mov eax, [lt_win]
    call wm_close
    jmp .end
.fail:
    mov byte [gfxt_ok], 0
    mov eax, [lt_win]
    call wm_close
.end:
    call gfx_text
    mov esi, lt_pass
    cmp byte [gfxt_ok], 1
    je .say
    mov esi, lt_fail
.say:
    jmp puts
.open:                          ; -> CF if no window
    mov eax, LT_X
    mov ebx, LT_Y
    mov ecx, 200
    mov edx, 100
    mov esi, lt_title
    call wm_create
    mov [lt_win], eax
    cmp eax, -1
    stc
    je .r
    call wm_redraw
    clc
.r:
    ret
.probe:                         ; dl = expected colour at the glyph's corner
    mov eax, LT_PX
    mov ebx, LT_PY
    call gfx_getpixel
    cmp cl, dl
    je .same
    mov byte [gfxt_ok], 0
.same:
    ret

; buttontest: a window with a label and a button. Keys go to the widgets
; until Esc; then the shell's queue is read. One Enter (or Space) on the
; press on the button must have posted one MSG_BUTTON with its code, and
; nothing else may have arrived. Prints the number of events.
BT_CODE equ 0x0B7
BT_BX equ 4                     ; the button, in the client area
BT_BY equ 16

cmd_buttontest_run:
    call .drain                 ; nothing old in the shell's queue
    call gfx_mode13
    jnc .ok
    mov esi, bt_nomem
    jmp puts
.ok:
    mov eax, LT_X
    mov ebx, LT_Y
    mov ecx, 200
    mov edx, 100
    mov esi, bt_title
    call wm_create
    mov [lt_win], eax
    mov ebx, LT_LX
    mov ecx, LT_LY
    mov esi, bt_label
    call wg_label
    mov eax, [lt_win]
    mov ebx, BT_BX
    mov ecx, BT_BY
    mov esi, bt_text
    mov edx, BT_CODE
    call wg_button
    call wm_redraw
    mov eax, LT_X + 1 + BT_BX   ; the box's top left: raised light
    mov ebx, LT_Y + 1 + WM_TITLE_H + BT_BY
    call gfx_getpixel
    mov [bt_box], cl
.key:
    call kbd_getscan
    call kbd_shift_track
    je .key
    cmp al, 0x80
    jae .key
    cmp al, 0x01
    je .end
    call kbd_ascii
    test al, al
    jz .key
    call wg_key
    jmp .key
.end:
    mov eax, [lt_win]
    call wm_close
    call gfx_text
    cmp byte [bt_box], TH_LIGHT
    jne .bad
    mov dword [bt_n], 0
    mov dword [bt_other], 0
.read:                          ; count what arrived
    mov edi, [proc_cur]
    call msg_slot
    cmp byte [msg_count+eax], 0
    je .count
    call sys_recv
    cmp eax, MSG_BUTTON | BT_CODE
    jne .other
    inc dword [bt_n]
    jmp .read
.other:
    inc dword [bt_other]
    jmp .read
.count:
    cmp dword [bt_other], 0
    jne .bad
    mov esi, bt_none
    cmp dword [bt_n], 0
    je .say
    mov esi, bt_pass            ; "button: PASS (n)", n events
    call puts
    mov eax, [bt_n]
    call itoa
    mov esi, num_buf
    call puts
    mov esi, bt_pass2
    jmp .say
.bad:
    mov esi, bt_fail
.say:
    jmp puts
.drain:
    mov edi, [proc_cur]
    call msg_slot
    cmp byte [msg_count+eax], 0
    je .drained
    call sys_recv
    jmp .drain
.drained:
    ret

bt_title db 'Buttons', 0
bt_label db 'Press Enter:', 0
bt_text db 'OK', 0
bt_pass db 'button: PASS (', 0
bt_pass2 db ')', 10, 0
bt_fail db 'button: FAIL', 10, 0
bt_none db 'button: no event', 10, 0
bt_nomem db 'button: no memory for graphics', 10, 0
bt_box db 0
align 4
bt_n dd 0
bt_other dd 0

; fieldtest: a window with a label and an edit field. Keys go to the
; widgets until Enter or Esc (which the field does not use). Then a pixel
; of the field's box is read back and the field's text is printed:
; field: PASS "text".
FT_FX equ 44                    ; the field, in the client area, 10 pixels
                                ; right of the 5-character label
FT_FY equ 2
FT_MAX equ 16

cmd_fieldtest_run:
    mov byte [fd_buf], 0
    call gfx_mode13
    jnc .ok
    mov esi, fd_nomem
    jmp puts
.ok:
    mov eax, LT_X
    mov ebx, LT_Y
    mov ecx, 200
    mov edx, 100
    mov esi, fd_title
    call wm_create
    mov [lt_win], eax
    mov ebx, LT_LX
    mov ecx, LT_LY
    mov esi, fd_label
    call wg_label
    mov eax, [lt_win]
    mov ebx, FT_FX
    mov ecx, FT_FY
    mov esi, fd_buf
    mov edx, FT_MAX
    call wg_field
.draw:
    call wm_redraw
.key:
    call kbd_getscan
    call kbd_shift_track
    je .key
    cmp al, 0x80
    jae .key
    cmp al, 0x01
    je .end
    call clip_key               ; Ctrl+Ins, Shift+Ins, ... (2.3-clipboard)
    jnc .send2
    mov ah, 8
    cmp al, 0x0E                ; Backspace
    je .send
    call kbd_ascii
    mov ah, al
    test al, al
    jz .key
.send:
    mov al, ah
.send2:
    call wg_key
    jnc .draw
    cmp al, 10                  ; Enter: not the field's
    jne .key
.end:
    mov eax, LT_X + 1 + FT_FX   ; the box's top left: sunken shadow
    mov ebx, LT_Y + 1 + WM_TITLE_H + FT_FY
    call gfx_getpixel
    mov [bt_box], cl
    mov eax, [lt_win]
    call wm_close
    call gfx_text
    mov esi, fd_fail
    cmp byte [bt_box], TH_SHADOW
    jne .say
    mov esi, fd_pass
    call puts
    mov esi, fd_buf
    call puts
    mov esi, fd_end
.say:
    jmp puts

; listtest: a window with a label and a list of four names. Keys go to the
; widgets until Enter or Esc; Down and Up move the selection. Then a pixel
; of the selected row under its text is read back (black: the bar) and the selected
; name is printed: list: <name>.
LS_X equ 44                     ; the list, in the client area, 10 pixels
                                ; right of the 5-character label
LS_Y equ 2

cmd_listtest_run:
    call gfx_mode13
    jnc .ok
    mov esi, ls_nomem
    jmp puts
.ok:
    mov eax, LT_X
    mov ebx, LT_Y
    mov ecx, 200
    mov edx, 100
    mov esi, ls_title
    call wm_create
    mov [lt_win], eax
    mov ebx, LT_LX
    mov ecx, LT_LY
    mov esi, ls_label
    call wg_label
    mov eax, [lt_win]
    mov ebx, LS_X
    mov ecx, LS_Y
    mov esi, ls_items
    mov edx, LS_N
    call wg_list
    mov [ls_id], eax
.draw:
    call wm_redraw
.key:
    call kbd_getscan
    call kbd_shift_track
    je .key
    cmp al, 0x80
    jae .key                    ; releases, and the 0xE0 before an arrow
    cmp al, 0x01
    je .end
    mov ah, WK_DOWN
    cmp al, 0x50
    je .send
    mov ah, WK_UP
    cmp al, 0x48
    je .send
    call kbd_ascii
    mov ah, al
    test al, al
    jz .key
.send:
    mov al, ah
    call wg_key
    jnc .draw
    cmp al, 10                  ; Enter: not the list's
    jne .key
.end:
    mov eax, [ls_id]
    call wg_selected
    mov [ls_sel], eax
    imul ebx, eax, GFX_CELL_H   ; the selected row's bottom left pixel: in
    add ebx, LT_Y + 1 + WM_TITLE_H + LS_Y + TH_BEVEL_W + WG_BTN_PAD + GFX_CELL_H - 1
    mov eax, LT_X + 1 + LS_X + TH_BEVEL_W + WG_BTN_PAD  ; the bar, below the glyph
    call gfx_getpixel
    mov [bt_box], cl
    mov eax, [lt_win]
    call wm_close
    call gfx_text
    mov esi, ls_fail
    cmp byte [bt_box], WM_TEXT
    jne .say
    mov esi, ls_pass
    call puts
    mov eax, [ls_sel]
    mov esi, [ls_items+eax*4]
    call puts
    mov esi, wf_nl
.say:
    jmp puts

; scrolltest (2.0.2): a list of ten items in a window that shows only a
; few rows. Moves the selection to item 8, redraws, and checks that the
; list scrolled (WG_TOP > 0, the selection still shown), that
; wg_list_item maps the rows drawn to the right items, and that the black
; selection bar is on the screen row the item is drawn in. Prints
; scroll: PASS or scroll: FAIL.
SC_N equ 10
SC_X equ 4
SC_Y equ 2
SC_SEL equ 8

cmd_scrolltest_run:
    call gfx_mode13
    jnc .ok
    mov esi, sc_nomem
    jmp puts
.ok:
    pushad
    mov byte [sc_ok], 1
    mov eax, LT_X
    mov ebx, LT_Y
    mov ecx, 160
    mov edx, 60
    mov esi, sc_title
    call wm_create
    mov [lt_win], eax
    mov ebx, SC_X
    mov ecx, SC_Y
    mov esi, sc_items
    mov edx, SC_N
    call wg_list
    mov [sc_id], eax
    call wm_redraw
    imul edi, eax, WG_SIZE
    add edi, wg_table
    mov eax, [edi+WG_ROWS]
    cmp eax, 2                  ; the window must show some rows ...
    jb .bad
    cmp eax, SC_N               ; ... but not all of them
    jae .bad
    mov ecx, SC_SEL
.down:
    mov al, WK_DOWN
    push ecx
    push edi
    call wg_key
    pop edi
    pop ecx
    loop .down
    call wm_redraw
    cmp dword [edi+WG_SEL], SC_SEL
    jne .bad
    mov eax, [edi+WG_TOP]
    test eax, eax
    jz .bad                     ; did not scroll
    mov edx, SC_SEL
    sub edx, eax                ; the selection's row as drawn
    jb .bad
    cmp edx, [edi+WG_ROWS]
    jae .bad
    mov [sc_row], edx
    ; rows map to items past the scroll
    mov eax, [sc_id]
    xor ebx, ebx
    call wg_list_item
    jc .bad
    cmp eax, [edi+WG_TOP]
    jne .bad
    mov eax, [sc_id]
    mov ebx, [sc_row]
    call wg_list_item
    jc .bad
    cmp eax, SC_SEL
    jne .bad
    mov eax, [sc_id]
    mov ebx, [edi+WG_ROWS]
    call wg_list_item
    jnc .bad                    ; past the last row shown
    ; the bar is drawn in the selection's row, not in row 0
    imul ebx, [sc_row], GFX_CELL_H
    add ebx, LT_Y + 1 + WM_TITLE_H + SC_Y + TH_BEVEL_W + WG_BTN_PAD + GFX_CELL_H - 1
    mov eax, LT_X + 1 + SC_X + TH_BEVEL_W + WG_BTN_PAD
    call gfx_getpixel
    cmp cl, WM_TEXT
    jne .bad
    mov ebx, LT_Y + 1 + WM_TITLE_H + SC_Y + TH_BEVEL_W + WG_BTN_PAD + GFX_CELL_H - 1
    mov eax, LT_X + 1 + SC_X + TH_BEVEL_W + WG_BTN_PAD
    call gfx_getpixel
    cmp cl, WG_WELL_FILL
    je .done
.bad:
    mov byte [sc_ok], 0
.done:
    mov eax, [lt_win]
    call wm_close
    call gfx_text
    mov esi, sc_pass
    cmp byte [sc_ok], 1
    je .say
    mov esi, sc_fail
.say:
    call puts
    popad
    ret

sc_title db 'Scroll', 0
sc_i0 db 'Item 0', 0
sc_i1 db 'Item 1', 0
sc_i2 db 'Item 2', 0
sc_i3 db 'Item 3', 0
sc_i4 db 'Item 4', 0
sc_i5 db 'Item 5', 0
sc_i6 db 'Item 6', 0
sc_i7 db 'Item 7', 0
sc_i8 db 'Item 8', 0
sc_i9 db 'Item 9', 0
sc_pass db 'scroll: PASS', 10, 0
sc_fail db 'scroll: FAIL', 10, 0
sc_nomem db 'scroll: no memory for graphics', 10, 0
sc_ok db 0
align 4
sc_items dd sc_i0, sc_i1, sc_i2, sc_i3, sc_i4, sc_i5, sc_i6, sc_i7, sc_i8, sc_i9
sc_id dd 0
sc_row dd 0

LS_N equ 4
ls_title db 'Lists', 0
ls_label db 'Pick:', 0
ls_i0 db 'Acorn', 0
ls_i1 db 'Beech', 0
ls_i2 db 'Cedar', 0
ls_i3 db 'Dogwood', 0
ls_pass db 'list: ', 0
ls_fail db 'list: FAIL', 10, 0
ls_nomem db 'list: no memory for graphics', 10, 0
align 4
ls_items dd ls_i0, ls_i1, ls_i2, ls_i3
ls_id dd 0
ls_sel dd 0

fd_title db 'Fields', 0
fd_label db 'Name:', 0
fd_pass db 'field: PASS "', 0
fd_end db '"', 10, 0
fd_fail db 'field: FAIL', 10, 0
fd_nomem db 'field: no memory for graphics', 10, 0
fd_buf times FT_MAX + 1 db 0

; bevwidgets (2.3-bevel-default): a window with a button (up then pressed),
; a field, a list and a group box. Reads back light / face / dark (or the
; etched groove) pixels of each and prints `bevwidgets: PASS`.
BW_X equ 40
BW_Y equ 20
BW_W equ 240
BW_H equ 160
BW_BX equ 8
BW_BY equ 8
BW_FX equ 8
BW_FY equ 36
BW_LX equ 120
BW_LY equ 8
BW_GX equ 8
BW_GY equ 72
BW_GW equ 200
BW_GH equ 48

cmd_bevwidgets_run:
    call gfx_mode13
    mov esi, bw_fail
    jc .say
    mov byte [gfxt_ok], 1
    mov byte [fd_buf], 0
    mov dword [bw_win2], -1
    mov eax, BW_X
    mov ebx, BW_Y
    mov ecx, BW_W
    mov edx, BW_H
    mov esi, bw_title
    call wm_create
    mov [lt_win], eax
    cmp eax, -1
    je .fail
    ; group first in the table: must not steal keys, focus or hits
    mov ebx, BW_GX
    mov ecx, BW_GY
    mov esi, bw_grp
    mov edx, BW_GW
    mov edi, BW_GH
    call wg_group
    mov [bw_gid], eax
    mov eax, [lt_win]
    mov ebx, BW_BX
    mov ecx, BW_BY
    mov esi, bw_btn
    mov edx, 1
    call wg_button
    mov [bw_bid], eax
    mov eax, [lt_win]
    mov ebx, BW_FX
    mov ecx, BW_FY
    mov esi, fd_buf
    mov edx, 8
    call wg_field
    mov [bw_fid], eax
    mov eax, [lt_win]
    mov ebx, BW_LX
    mov ecx, BW_LY
    mov esi, ls_items
    mov edx, 2
    call wg_list
    mov [bw_lid], eax
    call wm_redraw
    ; button up: raised light / face / dark
    mov eax, BW_X + 1 + BW_BX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY
    mov dl, TH_LIGHT
    call .probe
    mov eax, BW_X + 1 + BW_BX + TH_BEVEL_W + WG_BTN_PAD
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY + TH_BEVEL_W + WG_BTN_PAD
    mov dl, WG_BTN_FILL
    call .probe
    mov eax, BW_X + 1 + BW_BX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY + GFX_CELL_H + WG_CHROME - 1
    mov dl, TH_DARK            ; outer bottom row (raised)
    call .probe
    ; button pressed via wg_pressdraw (sets state and redraws)
    mov eax, [bw_bid]
    mov ebx, 1
    call wg_pressdraw
    mov eax, BW_X + 1 + BW_BX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY
    mov dl, TH_SHADOW
    call .probe
    mov eax, BW_X + 1 + BW_BX + 1
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY + 1
    mov dl, TH_DARK
    call .probe
    mov eax, BW_X + 1 + BW_BX + TH_BEVEL_W + WG_BTN_PAD + 1
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_BY + TH_BEVEL_W + WG_BTN_PAD + 1
    mov dl, WG_BTN_FILL
    call .probe
    ; field: sunken well
    mov eax, BW_X + 1 + BW_FX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_FY
    mov dl, TH_SHADOW
    call .probe
    mov eax, BW_X + 1 + BW_FX + 1
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_FY + 1
    mov dl, TH_DARK
    call .probe
    mov eax, BW_X + 1 + BW_FX + TH_BEVEL_W + WG_BTN_PAD
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_FY + TH_BEVEL_W + WG_BTN_PAD
    mov dl, WG_WELL_FILL
    call .probe
    ; list: sunken well (face just inside the bevel, not the selected row)
    mov eax, BW_X + 1 + BW_LX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_LY
    mov dl, TH_SHADOW
    call .probe
    mov eax, BW_X + 1 + BW_LX + TH_BEVEL_W
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_LY + TH_BEVEL_W
    mov dl, WG_WELL_FILL
    call .probe
    ; group: etched groove (away from the caption on the left)
    mov eax, BW_X + 1 + BW_GX + BW_GW - 1
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_GY
    mov dl, TH_LIGHT            ; etched outer top-right takes BR colour
    call .probe
    mov eax, BW_X + 1 + BW_GX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_GY + BW_GH - 1
    mov dl, TH_LIGHT            ; outer bottom row
    call .probe
    mov eax, BW_X + 1 + BW_GX + BW_GW - 2
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_GY + 1
    mov dl, TH_SHADOW           ; inner top-right takes inner BR colour
    call .probe
    mov eax, BW_X + 1 + BW_GX
    mov ebx, BW_Y + 1 + WM_TITLE_H + BW_GY + 20
    mov dl, TH_SHADOW           ; outer left column, below the caption
    call .probe
    ; group takes no keys / no hits / no focus (Sarah follow-up)
    mov eax, [lt_win]
    mov ebx, BW_GX + 4
    mov ecx, BW_GY + 20
    call wg_hit                 ; on the group frame: not a hit
    cmp eax, -1
    jne .fail
    mov eax, [lt_win]
    mov ebx, BW_BX + 2
    mov ecx, BW_BY + 2
    call wg_hit                 ; on the button
    cmp eax, [bw_bid]
    jne .fail
    mov eax, [bw_gid]
    call wg_setfocus            ; group refuses the focus
    jnc .fail
    mov eax, [bw_bid]
    call wg_setfocus
    jc .fail
    mov al, 9                   ; Tab cycles past the group to the field
    call wg_key
    jc .fail
    mov eax, [wg_cur]
    cmp eax, [bw_fid]
    jne .fail
    mov al, 9
    call wg_key
    mov eax, [wg_cur]
    cmp eax, [bw_lid]
    jne .fail
    mov al, 9
    call wg_key
    mov eax, [wg_cur]
    cmp eax, [bw_bid]           ; wraps; never lands on the group
    jne .fail
    ; a new top window clears wg_cur (Sarah #175); raising the other
    ; window again also clears when focus changes
    mov eax, [bw_bid]
    call wg_setfocus
    jc .fail
    mov eax, BW_X + 140
    mov ebx, BW_Y
    mov ecx, 100
    mov edx, 80
    mov esi, bw_title
    call wm_create
    cmp eax, -1
    je .fail
    mov [bw_win2], eax
    cmp dword [wg_cur], -1      ; create put it on top
    jne .fail
    mov eax, [lt_win]
    call wm_raise               ; focus back to the first window
    mov eax, [bw_bid]
    call wg_setfocus
    jc .fail
    mov eax, [bw_win2]
    call wm_raise               ; focus change: clear again
    cmp dword [wg_cur], -1
    jne .fail
    mov eax, [bw_win2]
    call wm_close
    mov dword [bw_win2], -1
    ; edge chrome: a button flush with the client bottom still draws
    mov eax, [lt_win]
    call wm_close
    mov eax, BW_X
    mov ebx, BW_Y
    mov ecx, 120
    mov edx, 80
    mov esi, bw_title
    call wm_create
    mov [lt_win], eax
    cmp eax, -1
    je .fail
    ; client height = 80 - WM_TITLE_H - 2; place button so its bottom
    ; sits on the client edge (WG_CHROME-aware)
    mov ebx, 4
    mov ecx, 80 - WM_TITLE_H - 2 - (GFX_CELL_H + WG_CHROME)
    mov esi, bw_btn
    mov edx, 1
    call wg_button
    call wm_redraw
    mov eax, BW_X + 1 + 4
    mov ebx, BW_Y + 1 + WM_TITLE_H + (80 - WM_TITLE_H - 2 - (GFX_CELL_H + WG_CHROME))
    mov dl, TH_LIGHT            ; raised top edge still on-screen
    call .probe
    mov eax, BW_X + 1 + 4
    mov ebx, BW_Y + 1 + WM_TITLE_H + (80 - WM_TITLE_H - 2) - 1
    mov dl, TH_DARK             ; raised bottom edge at the client edge
    call .probe
    mov eax, [lt_win]
    call wm_close
    jmp .end
.fail:
    mov byte [gfxt_ok], 0
    mov eax, [bw_win2]
    cmp eax, -1
    je .nof2
    call wm_close
.nof2:
    mov eax, [lt_win]
    call wm_close
.end:
    call gfx_text
    mov esi, bw_pass
    cmp byte [gfxt_ok], 1
    je .say
    mov esi, bw_fail
.say:
    jmp puts
.probe:                         ; dl = expected at (eax, ebx)
    push edx
    call gfx_getpixel
    pop edx
    cmp cl, dl
    je .same
    mov byte [gfxt_ok], 0
.same:
    ret

bw_title db 'Bevels', 0
bw_btn db 'OK', 0
bw_grp db 'Group', 0
bw_pass db 'bevwidgets: PASS', 10, 0
bw_fail db 'bevwidgets: FAIL', 10, 0
align 4
bw_bid dd 0
bw_fid dd 0
bw_lid dd 0
bw_gid dd 0
bw_win2 dd -1

; nbtest (2.6-notebook): a window with a three-tab notebook; probes the
; selected tab's raised face, the page well, the page label ink, then
; switches to tab 1 via wg_nbclick and checks the new face / page label.
NB_X equ 40
NB_Y equ 20
NB_W equ 240
NB_H equ 140
NB_WX equ 8
NB_WY equ 8
NB_WW equ 220
NB_WH equ 100

cmd_nbtest_run:
    call gfx_mode13
    mov esi, nb_fail
    jc .say
    mov byte [gfxt_ok], 1
    mov byte [nb_stage], '0'
    mov eax, NB_X
    mov ebx, NB_Y
    mov ecx, NB_W
    mov edx, NB_H
    mov esi, nb_title
    call wm_create
    mov [lt_win], eax
    cmp eax, -1
    je .fail
    mov byte [nb_stage], '1'
    mov ebx, NB_WX
    mov ecx, NB_WY
    mov esi, nb_tabs
    mov edx, 3
    mov edi, NB_WW
    mov ebp, NB_WH
    call wg_notebook
    mov [nb_id], eax
    cmp eax, -1
    je .fail
    mov byte [nb_stage], '2'
    call wm_redraw
    ; selected tab 0: raised light at its top-left
    mov eax, NB_X + 1 + NB_WX
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY
    mov dl, TH_LIGHT
    mov byte [nb_stage], '3'
    call .must
    ; face just inside the bevel, above the label row
    mov eax, NB_X + 1 + NB_WX + TH_BEVEL_W
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + TH_BEVEL_W
    mov dl, TH_FACE
    mov byte [nb_stage], 'a'
    call .must
    mov eax, NB_X + 1 + NB_WX
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + NB_TAB_H
    mov dl, TH_SHADOW
    mov byte [nb_stage], 'b'
    call .must
    ; page body: below the label band (label uses the top of the well)
    mov eax, NB_X + 1 + NB_WX + TH_BEVEL_W + WG_BTN_PAD
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + NB_TAB_H + TH_BEVEL_W + WG_BTN_PAD + GFX_CELL_H
    mov dl, WG_WELL_FILL
    mov byte [nb_stage], 'c'
    call .must
    mov esi, nb_t0
    mov ecx, FONT_9
    call gfx_strwidth_p
    add eax, NB_TAB_PAD
    add eax, 4
    mov ebx, eax
    mov eax, [nb_id]
    mov ecx, 4
    mov byte [nb_stage], 'd'
    call wg_nbclick
    jc .fail
    mov eax, [nb_id]
    imul eax, WG_SIZE
    cmp dword [wg_table+eax+WG_SEL], 1
    mov byte [nb_stage], 'e'
    jne .fail
    call wm_redraw
    mov esi, nb_t0
    mov ecx, FONT_9
    call gfx_strwidth_p
    add eax, NB_TAB_PAD
    add eax, NB_X + 1 + NB_WX + TH_BEVEL_W
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + TH_BEVEL_W
    mov dl, TH_FACE
    mov byte [nb_stage], 'f'
    call .must
    mov eax, NB_X + 1 + NB_WX + TH_BEVEL_W
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + TH_BEVEL_W
    mov dl, TH_TITLE_IDLE
    mov byte [nb_stage], 'g'
    call .must
    mov eax, NB_X + 1 + NB_WX + TH_BEVEL_W + WG_BTN_PAD
    mov ebx, NB_Y + 1 + WM_TITLE_H + NB_WY + NB_TAB_H + TH_BEVEL_W + WG_BTN_PAD + GFX_CELL_H
    mov dl, WG_WELL_FILL
    mov byte [nb_stage], 'h'
    call .must
    mov eax, [nb_id]
    mov byte [nb_stage], 'i'
    call wg_setfocus
    jc .fail
    mov al, WK_RIGHT
    mov byte [nb_stage], 'j'
    call wg_key
    jc .fail
    mov eax, [nb_id]
    imul eax, WG_SIZE
    cmp dword [wg_table+eax+WG_SEL], 2
    mov byte [nb_stage], 'k'
    jne .fail
    mov eax, [lt_win]
    call wm_close
    jmp .end
.fail:
    mov byte [gfxt_ok], 0
    mov eax, [lt_win]
    call wm_close
.end:
    call gfx_text
    mov esi, nb_pass
    cmp byte [gfxt_ok], 1
    je .say
    mov esi, nb_fail
    call puts
    mov al, [nb_stage]
    call putc
    mov esi, nb_nl
.say:
    jmp puts
.must:                          ; dl at (eax,ebx) or fail
    push edx
    call gfx_getpixel
    pop edx
    cmp cl, dl
    je .mok
    mov byte [gfxt_ok], 0
    pop eax                     ; drop return into after_light chain
    jmp .fail
.mok:
    ret

nb_title db 'Notebook', 0
nb_t0 db 'One', 0
nb_t1 db 'Two', 0
nb_t2 db 'Three', 0
nb_tabs dd nb_t0, nb_t1, nb_t2
nb_pass db 'nbtest: PASS', 10, 0
nb_fail db 'nbtest: FAIL at ', 0
nb_nl db 10, 0
nb_stage db '0'
align 4
nb_id dd 0

lt_title db 'Labels', 0
lt_text db 'Name: Squirrel', 0
lt_pass db 'label: PASS', 10, 0
lt_fail db 'label: FAIL', 10, 0
align 4
lt_win dd -1
wg_cx dd 0
wg_cy dd 0
wg_cw dd 0
wg_ch dd 0
wg_curp dd 0                    ; console: address of the cursor's cell
wg_cur dd -1                    ; focused widget id, or -1
wg_hitid dd -1
wg_boxw dd 0
wg_boxh dd 0
wg_nb_x dd 0
wg_nb_y dd 0
wg_nb_w dd 0
wg_nb_h dd 0
wg_nb_ox dd 0
wg_nb_tw dd 0
wg_table times WG_MAX * WG_SIZE db 0
