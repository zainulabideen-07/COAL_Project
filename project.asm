; ============================================================================
; SUPER MARIO ENGINE (DOS 16-BIT x86 NASM ASSEMBLY - .COM EXECUTABLE)
; Course:   EL2003 - Computer Organization and Assembly Language
; Target:   DOSBox (v0.74-3 or later) / 8086 Real Mode
; Assemble: nasm -f bin project_2.asm -o project.com
; Rules:    Strict 16-bit registers only (NO EAX/EBX/ECX/EDX/ESI/EDI/EBP/ESP)
;           Single flat org 100h memory layout (no section/global directives)
; ============================================================================

org 100h

jmp     start

; ============================================================================
; CONSTANTS & CONFIGURATION
; ============================================================================
SCREEN_W        equ 320
SCREEN_H        equ 200
VRAM_SEG        equ 0A000h
HUD_HEIGHT      equ 16                  ; Top 16px (row 0) reserved for HUD

SMALL_MARIO_H   equ 16                  ; Small Mario height (16x16)
SUPER_MARIO_H   equ 24                  ; Super Mario height (16x24)
GROW_DELTA_H    equ (SUPER_MARIO_H - SMALL_MARIO_H) ; 8px height difference

; Game States (Jump Table Indexed)
STATE_TITLE     equ 0
STATE_PLAYING   equ 1
STATE_PAUSED    equ 2
STATE_DYING     equ 3
STATE_LIFE_LOST equ 4
STATE_WIN_SEQ   equ 5
STATE_COMPLETE  equ 6
STATE_GAMEOVER  equ 7
STATE_EXIT      equ 8

; Keyboard Scan Codes (Make codes; Break code = Make | 80h)
KEY_ESC         equ 01h
KEY_ENTER       equ 1Ch
KEY_LSHIFT      equ 2Ah
KEY_SPACE       equ 39h
KEY_P           equ 19h
KEY_UP          equ 48h
KEY_LEFT        equ 4Bh
KEY_RIGHT       equ 4Dh
KEY_DOWN        equ 50h
KEY_W           equ 11h
KEY_A           equ 1Eh
KEY_S           equ 1Fh
KEY_D           equ 20h
KEY_F1          equ 3Bh                 ; Debug: Set Time = 5s
KEY_F2          equ 3Ch                 ; Debug: Set Coins = 99
KEY_F3          equ 3Dh                 ; Debug: Toggle Super Mario

; VGA Mode 13h Default Palette Colors
COL_BLACK       equ 00h
COL_NAVY        equ 01h
COL_DARK_GREEN  equ 02h
COL_BROWN       equ 06h
COL_LIGHT_GRAY  equ 07h
COL_DARK_GRAY   equ 08h
COL_WHITE       equ 0Fh
COL_USED_BLK    equ 16h
COL_CASTLE      equ 18h
COL_FLAG_POLE   equ 1Ah
COL_MARIO_BLUE  equ 20h
COL_MARIO_RED   equ 28h
COL_BRICK       equ 28h
COL_GROUND_TOP  equ 2Ah
COL_PIPE        equ 2Ah
COL_GOLD        equ 2Ch
COL_QBLOCK      equ 2Ch
COL_HILL_DARK   equ 2Eh
COL_HILL        equ 2Fh
COL_PIPE_LIGHT  equ 30h
COL_SKY         equ 35h
COL_MARIO_SKIN  equ 42h
COL_STAIR       equ 43h
COL_PIPE_DARK   equ 78h

; Level & Tile Constants
TILE_SIZE       equ 16
LEVEL_COLS      equ 120                 ; 120 * 16 = 1920 pixels wide
LEVEL_ROWS      equ 12                  ; Rows 1..11 playable (y=16..191)
MAX_CAMERA_X    equ (LEVEL_COLS * TILE_SIZE) - SCREEN_W

TILE_EMPTY      equ 0
TILE_GROUND     equ 1
TILE_BRICK      equ 2
TILE_QBLOCK_C   equ 3                   ; '?' block containing coin
TILE_QBLOCK_M   equ 4                   ; '?' block containing mushroom
TILE_USED       equ 5                   ; Empty hit block
TILE_PIPE_TL    equ 6
TILE_PIPE_TR    equ 7
TILE_PIPE_L     equ 8
TILE_PIPE_R     equ 9
TILE_STAIR      equ 10
TILE_COIN       equ 11
TILE_FLAGPOLE   equ 12
TILE_FLAGTOP    equ 13
TILE_CASTLE     equ 14

; 8.8 Fixed-Point Physics Constants (Tuned for 18.2 Hz PIT timer tick)
WALK_ACCEL      equ 0048h               ; 0.28 px/tick^2
FRICTION        equ 0038h               ; 0.22 px/tick^2
MAX_WALK_VX     equ 0280h               ; 2.50 px/tick
MAX_RUN_VX      equ 0400h               ; 4.00 px/tick
GRAVITY_FP      equ 00A8h               ; 0.65 px/tick^2
JUMP_VEL_FP     equ -0980h              ; -9.50 px/tick (clears 3-tile pipes)
JUMP_CUT_FP     equ -0380h              ; -3.50 px/tick variable jump cutoff
MAX_FALL_FP     equ 0780h               ; 7.50 px/tick terminal velocity
STOMP_BOUNCE_FP equ -0580h              ; -5.50 px/tick bounce off enemy
STOMP_HIGH_FP   equ -0800h              ; -8.00 px/tick bounce if jump held

; Enemy Constants
MAX_ENEMIES     equ 10
ENEMY_SIZE      equ 8                   ; Bytes per enemy record
ETYPE_NONE      equ 0
ETYPE_GOOMBA    equ 1
ETYPE_KOOPA     equ 2

ESTATE_WAIT     equ 0
ESTATE_WALK     equ 1
ESTATE_FLAT     equ 2
ESTATE_SHELL    equ 3
ESTATE_SLIDE    equ 4

; ============================================================================
; VARIABLES & GAME DATA
; ============================================================================
; --- System & Hardware Vectors ---
old_int9_off    dw 0
old_int9_seg    dw 0
old_int1c_off   dw 0
old_int1c_seg   dw 0
buffer_seg      dw 0                    ; Off-screen 64 KB frame buffer segment
tick_counter    dw 0                    ; Incremented by INT 1Ch ISR
last_tick       dw 0
sec_accum       dw 0                    ; Fractional accumulator for 1s clock
anim_tick       db 0

; --- State Machine ---
game_state      db STATE_TITLE
menu_choice     db 0                    ; 0 = START GAME, 1 = EXIT
state_timer     dw 0
win_phase       db 0
pit_death_flag  db 0

state_jump_table:
    dw DoStateTitle
    dw DoStatePlaying
    dw DoStatePaused
    dw DoStateDying
    dw DoStateLifeLost
    dw DoStateWinSeq
    dw DoStateComplete
    dw DoStateGameOver
    dw DoStateExit

; --- Keyboard State & Edge Locks ---
key_state       times 128 db 0
lock_enter      db 0
lock_up         db 0
lock_down       db 0
lock_p          db 0
lock_jump       db 0
lock_debug      db 0

; --- Hero State ---
mario_x         dw 32                   ; Whole world X (pixels)
mario_y         dw 144                  ; Whole world Y (top-left of sprite)
mario_x_frac    db 0                    ; 8.8 fractional X byte
mario_y_frac    db 0                    ; 8.8 fractional Y byte
mario_vx        dw 0                    ; Signed 8.8 fixed-point horizontal vel
mario_vy        dw 0                    ; Signed 8.8 fixed-point vertical vel
mario_on_ground db 1
mario_facing    db 1                    ; 1 = right, 0 = left
mario_form      db 0                    ; 0 = Small (16x16), 1 = Super (16x24)
mario_hp        db 1                    ; 1 = Small, 2 = Super
mario_invuln    db 0                    ; Damage invulnerability frames (blinks)
stomp_grace     db 0                    ; Silent post-stomp grace frames (no blink)
stomp_chain     db 0                    ; Consecutive stomps in single jump
camera_x        dw 0                    ; Horizontal camera scroll offset

; --- Score, Coins, Lives & Clock ---
score_lo        dw 0                    ; 32-bit score low word
score_hi        dw 0                    ; 32-bit score high word
time_bonus      dw 0                    ; Time left * 50 on level complete
final_score_lo  dw 0
final_score_hi  dw 0
mario_coins     db 0
mario_lives     db 3
game_time       dw 300                  ; Starts at 300 seconds

; --- Mushroom Power-Up & Pop-Up Coin ---
mush_active     db 0
mush_dir        db 1
mush_x          dw 0
mush_y          dw 0
mush_vy         dw 0

pop_coin_timer  db 0
pop_coin_x      dw 0
pop_coin_y      dw 0

; --- PC Speaker Non-Blocking Sound ---
sound_ticks     db 0

; --- Stomp Chain Table ---
stomp_points:
    dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 5000, 8000

; --- UI Text Strings ---
str_big_title   db 'SUPER MARIO', 0
str_subtitle    db 'E N G I N E', 0
str_menu_start  db 'START GAME', 0
str_menu_exit   db 'EXIT', 0
str_controls    db 'ARROWS:MOVE  SHIFT:RUN  SPACE:JUMP', 0
str_hud_score   db 'SCORE', 0
str_hud_coins   db 'COINS', 0
str_hud_world   db 'WORLD', 0
str_hud_time    db 'TIME', 0
str_hud_lives   db 'LIVES', 0
str_hud_health  db 'HEALTH', 0
str_world_val   db '1-1', 0
str_paused      db 'P A U S E D', 0
str_resume      db 'PRESS P TO RESUME', 0
str_esc_title   db 'PRESS ESC FOR TITLE', 0
str_world_intro db 'WORLD  1-1', 0
str_lives_left  db 'LIVES LEFT', 0
str_gameover    db 'GAME OVER', 0
str_final_lbl   db 'FINAL SCORE:', 0
str_coins_lbl   db 'COINS:', 0
str_time_lbl    db 'TIME:', 0
str_win_title   db 'LEVEL COMPLETE!', 0
str_score_col   db 'SCORE', 0
str_coins_col   db 'COINS', 0
str_tleft_col   db 'TIME LEFT', 0
str_tbon_col    db 'TIME BONUS', 0
str_fscore_col  db 'FINAL SCORE', 0
str_press_ent   db 'PRESS ENTER TO CONTINUE', 0
str_ent_title   db 'PRESS ENTER FOR THE TITLE', 0
num_buf         db '000000', 0

; ============================================================================
; ENEMY TABLE (8 bytes per record: type, state, dir, timer, x(2), y(2))
; Includes 7 Goombas and 3 Koopa Troopas
; ============================================================================
enemies:
    times (MAX_ENEMIES * ENEMY_SIZE) db 0

enemies_init:
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 250, 144
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 390, 144
    db ETYPE_KOOPA,  ESTATE_WAIT, -1, 0
    dw 560, 144
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 710, 144
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 745, 144
    db ETYPE_KOOPA,  ESTATE_WAIT, -1, 0
    dw 1010, 96                         ; Koopa patrolling high brick bridge
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 1150, 144
    db ETYPE_KOOPA,  ESTATE_WAIT, -1, 0
    dw 1330, 144
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 1490, 144
    db ETYPE_GOOMBA, ESTATE_WAIT, -1, 0
    dw 1540, 144

; ============================================================================
; ORIGINAL & WORKING LEVEL TILEMAPS (12 rows x 120 cols = 1440 bytes each)
; Row 0 = HUD; Rows 1..9 = Playfield; Rows 10..11 = Ground
; ============================================================================
level_map_orig:
    times (LEVEL_ROWS * LEVEL_COLS) db TILE_EMPTY

level_map:
    times (LEVEL_ROWS * LEVEL_COLS) db TILE_EMPTY

; ============================================================================
; SPRITES (Color 0 = Transparent)
; ============================================================================
; Small Mario Stand (16x16)
spr_mario_stand:
    db 0,0,0,0,28h,28h,28h,28h,28h,0,0,0,0,0,0,0
    db 0,0,0,28h,28h,28h,28h,28h,28h,28h,28h,28h,0,0,0,0
    db 0,0,0,06h,06h,06h,42h,42h,00h,42h,0,0,0,0,0,0
    db 0,0,06h,42h,06h,42h,42h,42h,00h,42h,42h,42h,0,0,0,0
    db 0,0,06h,42h,06h,06h,42h,42h,42h,06h,42h,42h,42h,0,0,0
    db 0,0,06h,06h,42h,42h,42h,42h,06h,06h,06h,06h,0,0,0,0
    db 0,0,0,0,42h,42h,42h,42h,42h,42h,42h,0,0,0,0,0
    db 0,0,0,28h,28h,20h,28h,28h,20h,28h,0,0,0,0,0,0
    db 0,0,28h,28h,28h,20h,28h,28h,20h,28h,28h,28h,0,0,0,0
    db 0,28h,28h,28h,28h,20h,20h,20h,20h,28h,28h,28h,28h,0,0,0
    db 0,42h,42h,28h,20h,2Ch,20h,20h,2Ch,20h,28h,42h,42h,0,0,0
    db 0,42h,42h,42h,20h,20h,20h,20h,20h,20h,42h,42h,42h,0,0,0
    db 0,42h,42h,20h,20h,20h,20h,20h,20h,20h,20h,42h,42h,0,0,0
    db 0,0,0,20h,20h,20h,0,0,20h,20h,20h,0,0,0,0,0
    db 0,0,06h,06h,06h,0,0,0,0,06h,06h,06h,0,0,0,0
    db 0,06h,06h,06h,06h,0,0,0,0,06h,06h,06h,06h,0,0,0

; Small Mario Run (16x16)
spr_mario_run:
    db 0,0,0,0,28h,28h,28h,28h,28h,0,0,0,0,0,0,0
    db 0,0,0,28h,28h,28h,28h,28h,28h,28h,28h,28h,0,0,0,0
    db 0,0,0,06h,06h,06h,42h,42h,00h,42h,0,0,0,0,0,0
    db 0,0,06h,42h,06h,42h,42h,42h,00h,42h,42h,42h,0,0,0,0
    db 0,0,06h,42h,06h,06h,42h,42h,42h,06h,42h,42h,42h,0,0,0
    db 0,0,06h,06h,42h,42h,42h,42h,06h,06h,06h,06h,0,0,0,0
    db 0,0,0,0,42h,42h,42h,42h,42h,42h,42h,0,0,0,0,0
    db 0,0,28h,28h,28h,20h,28h,28h,20h,28h,0,0,0,0,0,0
    db 0,28h,28h,28h,28h,20h,20h,20h,20h,28h,28h,42h,42h,0,0,0
    db 42h,42h,28h,28h,20h,2Ch,20h,20h,2Ch,20h,20h,42h,42h,0,0,0
    db 42h,42h,0,20h,20h,20h,20h,20h,20h,20h,20h,0,0,0,0,0
    db 0,0,20h,20h,20h,20h,20h,20h,20h,20h,20h,20h,0,0,0,0
    db 0,06h,06h,20h,20h,0,0,0,20h,20h,06h,06h,0,0,0,0
    db 0,06h,06h,0,0,0,0,0,0,0,06h,06h,06h,0,0,0
    db 0,06h,0,0,0,0,0,0,0,0,0,06h,06h,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; Small Mario Jump (16x16)
spr_mario_jump:
    db 0,0,0,0,0,0,0,0,0,0,0,42h,42h,42h,0,0
    db 0,0,0,0,28h,28h,28h,28h,28h,0,0,42h,42h,42h,0,0
    db 0,0,0,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,0,0,0
    db 0,0,0,06h,06h,06h,42h,42h,00h,42h,28h,28h,0,0,0,0
    db 0,0,06h,42h,06h,42h,42h,42h,00h,42h,42h,42h,0,0,0,0
    db 0,0,06h,42h,06h,06h,42h,42h,42h,06h,42h,42h,42h,0,0,0
    db 0,0,06h,06h,42h,42h,42h,42h,06h,06h,06h,06h,0,0,0,0
    db 0,0,0,0,42h,42h,42h,42h,42h,42h,42h,0,0,0,0,0
    db 0,28h,28h,28h,28h,20h,28h,28h,20h,28h,28h,0,0,0,0,0
    db 42h,42h,28h,28h,28h,20h,20h,20h,20h,20h,0,0,0,0,0,0
    db 42h,42h,0,20h,20h,2Ch,20h,20h,2Ch,20h,20h,0,0,0,0,0
    db 0,0,20h,20h,20h,20h,20h,20h,20h,20h,20h,20h,06h,0,0,0
    db 0,06h,06h,20h,20h,20h,0,0,20h,20h,20h,06h,06h,0,0,0
    db 0,06h,06h,0,0,0,0,0,0,0,0,06h,06h,0,0,0
    db 0,06h,06h,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; Super Mario Stand (16x24 - compact, proportional big Mario)
spr_super_mario:
    db 0,0,0,0,28h,28h,28h,28h,28h,28h,0,0,0,0,0,0
    db 0,0,0,28h,28h,28h,28h,28h,28h,28h,28h,28h,0,0,0,0
    db 0,0,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,0,0,0
    db 0,0,06h,06h,06h,42h,42h,42h,00h,42h,0,0,0,0,0,0
    db 0,06h,42h,06h,42h,42h,42h,42h,00h,42h,42h,42h,0,0,0,0
    db 0,06h,42h,06h,06h,42h,42h,42h,42h,06h,42h,42h,42h,0,0,0
    db 0,06h,06h,42h,42h,42h,42h,42h,06h,06h,06h,06h,06h,0,0,0
    db 0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0,0,0
    db 0,0,0,28h,28h,20h,28h,28h,20h,28h,28h,0,0,0,0,0
    db 0,0,28h,28h,28h,20h,28h,28h,20h,28h,28h,28h,0,0,0,0
    db 0,28h,28h,28h,28h,20h,20h,20h,20h,28h,28h,28h,28h,0,0,0
    db 0,28h,28h,28h,20h,2Ch,20h,20h,2Ch,20h,28h,28h,28h,0,0,0
    db 0,42h,42h,28h,20h,20h,20h,20h,20h,20h,28h,42h,42h,0,0,0
    db 0,42h,42h,42h,20h,20h,20h,20h,20h,20h,42h,42h,42h,0,0,0
    db 0,42h,42h,20h,20h,20h,20h,20h,20h,20h,20h,42h,42h,0,0,0
    db 0,0,0,20h,20h,20h,20h,20h,20h,20h,20h,0,0,0,0,0
    db 0,0,0,20h,20h,20h,0,0,20h,20h,20h,0,0,0,0,0
    db 0,0,0,20h,20h,20h,0,0,20h,20h,20h,0,0,0,0,0
    db 0,0,0,20h,20h,20h,0,0,20h,20h,20h,0,0,0,0,0
    db 0,0,0,20h,20h,20h,0,0,20h,20h,20h,0,0,0,0,0
    db 0,0,06h,06h,06h,06h,0,0,06h,06h,06h,06h,0,0,0,0
    db 0,06h,06h,06h,06h,06h,0,0,06h,06h,06h,06h,06h,0,0,0
    db 06h,06h,06h,06h,06h,06h,0,0,06h,06h,06h,06h,06h,06h,0,0
    db 06h,06h,06h,06h,06h,06h,0,0,06h,06h,06h,06h,06h,06h,0,0

; Goomba Walking (16x16)
spr_goomba:
    db 0,0,0,0,0,0,06h,06h,06h,06h,0,0,0,0,0,0
    db 0,0,0,0,0,06h,06h,06h,06h,06h,06h,0,0,0,0,0
    db 0,0,0,0,06h,06h,06h,06h,06h,06h,06h,06h,0,0,0,0
    db 0,0,0,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,0,0,0
    db 0,0,06h,06h,00h,00h,06h,06h,06h,06h,00h,00h,06h,06h,0,0
    db 0,06h,06h,06h,0Fh,00h,06h,06h,06h,06h,00h,0Fh,06h,06h,06h,0
    db 0,06h,06h,06h,0Fh,00h,06h,06h,06h,06h,00h,0Fh,06h,06h,06h,0
    db 06h,06h,06h,06h,0Fh,0Fh,06h,06h,06h,06h,0Fh,0Fh,06h,06h,06h,06h
    db 06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h
    db 0,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,0
    db 0,0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0,0
    db 0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0
    db 0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0
    db 0,0,00h,00h,00h,00h,42h,42h,42h,42h,00h,00h,00h,00h,0,0
    db 0,00h,00h,00h,00h,00h,0,0,0,0,00h,00h,00h,00h,00h,0
    db 0,00h,00h,00h,00h,00h,0,0,0,0,00h,00h,00h,00h,00h,0

; Goomba Flattened (16x16)
spr_goomba_flat:
    times (11 * 16) db 0
    db 0,0,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,0,0
    db 0,06h,06h,0Fh,00h,06h,06h,06h,06h,06h,06h,00h,0Fh,06h,06h,0
    db 06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h,06h
    db 0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0
    db 0,00h,00h,00h,0,0,0,0,0,0,0,0,00h,00h,00h,0

; Koopa Troopa Walking (16x16)
spr_koopa:
    db 0,0,0,0,0,0,2Ch,2Ch,2Ch,0,0,0,0,0,0,0
    db 0,0,0,0,0,2Ch,0Fh,00h,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,0,0,2Ch,0Fh,00h,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,0,0,0,2Ch,2Ch,2Ch,0,0,0,0,0,0,0
    db 0,0,0,0,0,2Ah,2Ah,2Ah,2Ch,0,0,0,0,0,0,0
    db 0,0,0,2Ah,2Ah,30h,2Ah,2Ah,2Ah,2Ah,0,0,0,0,0,0
    db 0,0,2Ah,30h,2Ah,2Ah,2Ah,30h,2Ah,2Ah,2Ah,0,0,0,0,0
    db 0,0,2Ah,2Ah,2Ah,30h,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,0,0,0,0
    db 0,0,0Fh,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,0Fh,0,0,0,0
    db 0,0,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0,0,0,0
    db 0,0,0,2Ch,2Ch,2Ch,2Ch,2Ch,2Ch,2Ch,2Ch,0,0,0,0,0
    db 0,0,0,0,2Ch,2Ch,0,0,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,0,2Ch,2Ch,0,0,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,2Ch,2Ch,2Ch,0,0,2Ch,2Ch,2Ch,0,0,0,0,0
    db 0,0,2Ch,2Ch,2Ch,2Ch,0,0,2Ch,2Ch,2Ch,2Ch,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; Koopa Shell (16x16)
spr_shell:
    times (5 * 16) db 0
    db 0,0,0,0,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,0,0,0,0
    db 0,0,0,2Ah,30h,2Ah,2Ah,2Ah,2Ah,30h,2Ah,2Ah,2Ah,0,0,0
    db 0,0,2Ah,2Ah,2Ah,30h,2Ah,2Ah,30h,2Ah,2Ah,2Ah,2Ah,2Ah,0,0
    db 0,0,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,0,0
    db 0,0,0Fh,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,2Ah,0Fh,0,0
    db 0,0,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0,0
    db 0,0,0,0Fh,0Fh,00h,0Fh,0Fh,0Fh,0Fh,00h,0Fh,0Fh,0,0,0
    db 0,0,0,0,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0,0,0,0
    db 0,0,0,0,0,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; Mushroom Power-Up (16x16)
spr_mushroom:
    db 0,0,0,0,0,28h,28h,28h,28h,28h,28h,0,0,0,0,0
    db 0,0,0,28h,28h,0Fh,0Fh,28h,28h,0Fh,0Fh,28h,28h,0,0,0
    db 0,0,28h,28h,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,28h,28h,0,0
    db 0,28h,28h,28h,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,0Fh,28h,28h,28h,0
    db 0,28h,0Fh,28h,28h,0Fh,0Fh,28h,28h,0Fh,0Fh,28h,28h,0Fh,28h,0
    db 28h,0Fh,0Fh,0Fh,28h,28h,28h,28h,28h,28h,28h,28h,0Fh,0Fh,0Fh,28h
    db 28h,0Fh,0Fh,0Fh,28h,28h,28h,28h,28h,28h,28h,28h,0Fh,0Fh,0Fh,28h
    db 28h,28h,0Fh,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,0Fh,28h,28h
    db 0,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,28h,0
    db 0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0
    db 0,0,42h,42h,42h,00h,42h,42h,42h,42h,00h,42h,42h,42h,0,0
    db 0,0,42h,42h,42h,00h,42h,42h,42h,42h,00h,42h,42h,42h,0,0
    db 0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0
    db 0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0
    db 0,0,0,0,42h,42h,42h,42h,42h,42h,42h,42h,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; Coin (16x16)
spr_coin:
    db 0,0,0,0,0,0,2Ch,2Ch,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,0,0,2Ch,2Ch,0Fh,0Fh,2Ch,2Ch,0,0,0,0,0
    db 0,0,0,0,2Ch,2Ch,0Fh,2Ch,2Ch,2Ch,2Ch,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ch,2Ah,2Ah,2Ch,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ah,2Ch,2Ch,2Ah,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,0Fh,2Ch,2Ch,2Ah,2Ah,2Ch,2Ch,0,0,0,0
    db 0,0,0,0,2Ch,2Ch,0Fh,2Ch,2Ch,2Ch,2Ch,2Ch,0,0,0,0
    db 0,0,0,0,0,2Ch,2Ch,0Fh,0Fh,2Ch,2Ch,0,0,0,0,0
    db 0,0,0,0,0,0,2Ch,2Ch,2Ch,2Ch,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

; 8x8 Heart Icon Bitmap (for HUD Health)
bmp_heart:
    db 00000000b
    db 01100110b
    db 11111111b
    db 11111111b
    db 11111111b
    db 01111110b
    db 00111100b
    db 00011000b

; ============================================================================
; 8x8 BITMAP FONT (ASCII 32..90: Space through 'Z')
; ============================================================================
font_8x8:
    db 00h,00h,00h,00h,00h,00h,00h,00h ; 32 ' '
    db 18h,18h,18h,18h,18h,00h,18h,00h ; 33 '!'
    db 6Ch,6Ch,24h,00h,00h,00h,00h,00h ; 34 '"'
    db 24h,7Eh,24h,24h,7Eh,24h,00h,00h ; 35 '#'
    db 18h,3Eh,60h,3Ch,06h,7Ch,18h,00h ; 36 '$'
    db 62h,64h,08h,10h,26h,46h,00h,00h ; 37 '%'
    db 30h,48h,30h,5Ah,4Ch,36h,00h,00h ; 38 '&'
    db 18h,18h,10h,00h,00h,00h,00h,00h ; 39 '''
    db 0Ch,18h,30h,30h,30h,18h,0Ch,00h ; 40 '('
    db 30h,18h,0Ch,0Ch,0Ch,18h,30h,00h ; 41 ')'
    db 00h,24h,18h,7Eh,18h,24h,00h,00h ; 42 '*'
    db 00h,18h,18h,7Eh,18h,18h,00h,00h ; 43 '+'
    db 00h,00h,00h,00h,00h,18h,18h,30h ; 44 ','
    db 00h,00h,00h,7Eh,00h,00h,00h,00h ; 45 '-'
    db 00h,00h,00h,00h,00h,18h,18h,00h ; 46 '.'
    db 02h,04h,08h,10h,20h,40h,00h,00h ; 47 '/'
    db 3Ch,66h,6Eh,76h,66h,3Ch,00h,00h ; 48 '0'
    db 18h,38h,18h,18h,18h,7Eh,00h,00h ; 49 '1'
    db 3Ch,66h,06h,1Ch,30h,7Eh,00h,00h ; 50 '2'
    db 3Ch,66h,0Ch,06h,66h,3Ch,00h,00h ; 51 '3'
    db 0Ch,1Ch,3Ch,6Ch,7Eh,0Ch,00h,00h ; 52 '4'
    db 7Eh,60h,7Ch,06h,66h,3Ch,00h,00h ; 53 '5'
    db 1Ch,30h,60h,7Ch,66h,3Ch,00h,00h ; 54 '6'
    db 7Eh,06h,0Ch,18h,30h,30h,00h,00h ; 55 '7'
    db 3Ch,66h,3Ch,66h,66h,3Ch,00h,00h ; 56 '8'
    db 3Ch,66h,3Eh,06h,0Ch,38h,00h,00h ; 57 '9'
    db 00h,18h,18h,00h,18h,18h,00h,00h ; 58 ':'
    db 00h,18h,18h,00h,18h,18h,30h,00h ; 59 ';'
    db 06h,0Ch,18h,30h,18h,0Ch,06h,00h ; 60 '<'
    db 00h,00h,7Eh,00h,7Eh,00h,00h,00h ; 61 '='
    db 60h,30h,18h,0Ch,18h,30h,60h,00h ; 62 '>'
    db 3Ch,66h,0Ch,18h,18h,00h,18h,00h ; 63 '?'
    db 3Ch,66h,6Eh,6Eh,60h,3Eh,00h,00h ; 64 '@'
    db 18h,3Ch,66h,66h,7Eh,66h,00h,00h ; 65 'A'
    db 7Ch,66h,7Ch,66h,66h,7Ch,00h,00h ; 66 'B'
    db 3Ch,66h,60h,60h,66h,3Ch,00h,00h ; 67 'C'
    db 78h,6Ch,66h,66h,6Ch,78h,00h,00h ; 68 'D'
    db 7Eh,60h,7Ch,60h,60h,7Eh,00h,00h ; 69 'E'
    db 7Eh,60h,7Ch,60h,60h,60h,00h,00h ; 70 'F'
    db 3Ch,66h,60h,6Eh,66h,3Eh,00h,00h ; 71 'G'
    db 66h,66h,7Eh,66h,66h,66h,00h,00h ; 72 'H'
    db 7Eh,18h,18h,18h,18h,7Eh,00h,00h ; 73 'I'
    db 1Eh,06h,06h,06h,66h,3Ch,00h,00h ; 74 'J'
    db 66h,6Ch,78h,78h,6Ch,66h,00h,00h ; 75 'K'
    db 60h,60h,60h,60h,60h,7Eh,00h,00h ; 76 'L'
    db 63h,77h,7Fh,6Bh,63h,63h,00h,00h ; 77 'M'
    db 66h,76h,7Eh,7Eh,6Eh,66h,00h,00h ; 78 'N'
    db 3Ch,66h,66h,66h,66h,3Ch,00h,00h ; 79 'O'
    db 7Ch,66h,66h,7Ch,60h,60h,00h,00h ; 80 'P'
    db 3Ch,66h,66h,66h,6Ch,36h,00h,00h ; 81 'Q'
    db 7Ch,66h,66h,7Ch,6Ch,66h,00h,00h ; 82 'R'
    db 3Ch,60h,3Ch,06h,66h,3Ch,00h,00h ; 83 'S'
    db 7Eh,18h,18h,18h,18h,18h,00h,00h ; 84 'T'
    db 66h,66h,66h,66h,66h,3Ch,00h,00h ; 85 'U'
    db 66h,66h,66h,66h,3Ch,18h,00h,00h ; 86 'V'
    db 63h,63h,6Bh,7Fh,77h,63h,00h,00h ; 87 'W'
    db 66h,3Ch,18h,18h,3Ch,66h,00h,00h ; 88 'X'
    db 66h,66h,3Ch,18h,18h,18h,00h,00h ; 89 'Y'
    db 7Eh,0Ch,18h,30h,60h,7Eh,00h,00h ; 90 'Z'

; ============================================================================
; ENTRY POINT
; ============================================================================
start:
    cld
    push    cs
    pop     ds
    push    cs
    pop     es

    ; Allocate off-screen 64 KB frame buffer segment right above CS
    mov     ax, cs
    add     ax, 1000h
    mov     [buffer_seg], ax

    ; Build original level map and copy to working map
    call    BuildOriginalMap
    call    ResetMap

    ; Install hardware interrupt handlers (INT 09h Keyboard & INT 1Ch Timer)
    call    InstallKeyboard
    call    InstallTimer

    ; Switch to VGA Mode 13h (320x200, 256 colors)
    mov     ax, 0013h
    int     10h

    mov     byte [game_state], STATE_TITLE
    mov     ax, [tick_counter]
    mov     [last_tick], ax

; ============================================================================
; MAIN GAME LOOP (Paced by System Timer INT 1Ch + VSync, Zero Flicker)
; ============================================================================
main_loop:
    mov     ax, [tick_counter]
    cmp     ax, [last_tick]
    je      main_loop
    mov     [last_tick], ax
    inc     byte [anim_tick]

    call    UpdateSound

    ; Dispatch current game state via Jump Table
    xor     bh, bh
    mov     bl, [game_state]
    cmp     bl, STATE_EXIT
    jbe     .valid_state
    mov     bl, STATE_EXIT
.valid_state:
    shl     bx, 1
    call    word [state_jump_table + bx]

    ; Check if EXIT state was entered
    cmp     byte [game_state], STATE_EXIT
    jne     ._jskip_1
    jmp     DoStateExit
._jskip_1:

    ; Synchronize with vertical retrace and blit off-screen buffer to VRAM
    call    WaitVSync
    call    FlipBuffer
    jmp     main_loop

; ============================================================================
; Procedure: DoStateExit
; ============================================================================
DoStateExit:
    in      al, 61h
    and     al, 0FCh
    out     61h, al

    call    RestoreTimer
    call    RestoreKeyboard

    mov     ax, 0003h
    int     10h

    mov     ax, 4C00h
    int     21h

; ============================================================================
; Procedure: InstallKeyboard / RestoreKeyboard / KeyboardISR
; ============================================================================
InstallKeyboard:
    push    ax
    push    bx
    push    dx
    push    es

    mov     ax, 3509h
    int     21h
    mov     [old_int9_off], bx
    mov     [old_int9_seg], es

    mov     ax, 2509h
    mov     dx, KeyboardISR
    int     21h

    pop     es
    pop     dx
    pop     bx
    pop     ax
    ret

RestoreKeyboard:
    push    ax
    push    dx
    push    ds

    mov     dx, [old_int9_off]
    mov     ds, [old_int9_seg]
    mov     ax, 2509h
    int     21h

    pop     ds
    pop     dx
    pop     ax
    ret

KeyboardISR:
    push    ax
    push    bx
    push    ds

    push    cs
    pop     ds

    in      al, 60h
    cmp     al, 0E0h                    ; Ignore extended scan code prefix
    jne     ._jskip_2
    jmp     .ack
._jskip_2:

    mov     bl, al
    and     bx, 007Fh
    test    al, 80h
    jnz     .released

    mov     byte [key_state + bx], 1
    jmp     .ack

.released:
    mov     byte [key_state + bx], 0

.ack:
    mov     al, 20h
    out     20h, al

    pop     ds
    pop     bx
    pop     ax
    iret

; ============================================================================
; Procedure: InstallTimer / RestoreTimer / TimerISR
; ============================================================================
InstallTimer:
    push    ax
    push    bx
    push    dx
    push    es

    mov     ax, 351Ch
    int     21h
    mov     [old_int1c_off], bx
    mov     [old_int1c_seg], es

    mov     ax, 251Ch
    mov     dx, TimerISR
    int     21h

    pop     es
    pop     dx
    pop     bx
    pop     ax
    ret

RestoreTimer:
    push    ax
    push    dx
    push    ds

    mov     dx, [old_int1c_off]
    mov     ds, [old_int1c_seg]
    mov     ax, 251Ch
    int     21h

    pop     ds
    pop     dx
    pop     ax
    ret

TimerISR:
    push    ds
    push    cs
    pop     ds
    inc     word [tick_counter]
    pop     ds
    jmp     far [cs:old_int1c_off]

; ============================================================================
; Procedure: PlayTone / UpdateSound
; ============================================================================
PlayTone:
    push    ax
    push    dx
    mov     dx, ax
    mov     al, 0B6h
    out     43h, al
    mov     al, dl
    out     42h, al
    mov     al, dh
    out     42h, al

    in      al, 61h
    or      al, 03h
    out     61h, al

    mov     [sound_ticks], bl
    pop     dx
    pop     ax
    ret

UpdateSound:
    cmp     byte [sound_ticks], 0
    je      .done
    dec     byte [sound_ticks]
    jnz     .done
    in      al, 61h
    and     al, 0FCh
    out     61h, al
.done:
    ret

; ============================================================================
; LEVEL MAP INITIALIZATION & RESET
; ============================================================================
BuildOriginalMap:
    push    ax
    push    bx
    push    cx
    push    di
    push    es

    cld
    push    cs
    pop     es

    ; Clear map to TILE_EMPTY
    mov     di, level_map_orig
    mov     cx, LEVEL_ROWS * LEVEL_COLS
    xor     al, al
    rep     stosb

    ; Ground on rows 10 and 11 with 3 pits (cols 27..29, 55..57, 85..87)
    xor     bx, bx
.ground_loop:
    cmp     bx, LEVEL_COLS
    jl      ._jskip_3
    jmp     .place_structures
._jskip_3:

    cmp     bx, 27
    jge     ._jskip_4
    jmp     .set_ground
._jskip_4:
    cmp     bx, 29
    jg      ._jskip_5
    jmp     .next_col
._jskip_5:

    cmp     bx, 55
    jl      .set_ground
    cmp     bx, 57
    jle     .next_col

    cmp     bx, 85
    jl      .set_ground
    cmp     bx, 87
    jle     .next_col

.set_ground:
    mov     byte [level_map_orig + 10 * LEVEL_COLS + bx], TILE_GROUND
    mov     byte [level_map_orig + 11 * LEVEL_COLS + bx], TILE_GROUND

.next_col:
    inc     bx
    jmp     .ground_loop

.place_structures:
    ; --- Platform 1 (Row 7, Cols 10..14) with early Mushroom block at Col 11 ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 10], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 11], TILE_QBLOCK_M
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 12], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 13], TILE_QBLOCK_C
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 14], TILE_BRICK

    ; --- High Coin Block (Row 4, Col 12) ---
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 12], TILE_QBLOCK_C

    ; --- Pipe 1: 2 tiles high (Cols 18..19, Rows 8..9) ---
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 18], TILE_PIPE_TL
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 19], TILE_PIPE_TR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 18], TILE_PIPE_L
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 19], TILE_PIPE_R

    ; --- Free Coins Above Pit 1 (Row 6, Cols 27..29) ---
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 27], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 28], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 29], TILE_COIN

    ; --- Pipe 2: 3 tiles high (Cols 33..34, Rows 7..9) ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 33], TILE_PIPE_TL
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 34], TILE_PIPE_TR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 33], TILE_PIPE_L
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 34], TILE_PIPE_R
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 33], TILE_PIPE_L
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 34], TILE_PIPE_R

    ; --- Brick Group 2 (Row 7, Cols 41..46) with Mushroom & Coin blocks ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 41], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 42], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 43], TILE_QBLOCK_C
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 44], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 45], TILE_QBLOCK_M
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 46], TILE_BRICK

    ; --- High Free Coins Above Brick Group 2 (Row 4, Cols 42..45) ---
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 42], TILE_COIN
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 43], TILE_COIN
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 44], TILE_COIN
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 45], TILE_COIN

    ; --- Pipe 3: 2 tiles high (Cols 50..51, Rows 8..9) ---
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 50], TILE_PIPE_TL
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 51], TILE_PIPE_TR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 50], TILE_PIPE_L
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 51], TILE_PIPE_R

    ; --- Free Coins Above Pit 2 (Row 6, Cols 55..57) ---
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 55], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 56], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 57], TILE_COIN

    ; --- High Brick Bridge (Row 7, Cols 61..67) ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 61], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 62], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 63], TILE_QBLOCK_C
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 64], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 65], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 66], TILE_QBLOCK_C
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 67], TILE_BRICK

    ; --- Mid-Level Staircase (Cols 74..77) ---
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 74], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 75], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 75], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 76], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 76], TILE_STAIR
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 76], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 77], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 77], TILE_STAIR
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 77], TILE_STAIR
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 77], TILE_STAIR

    ; --- Free Coins Above Pit 3 (Row 6, Cols 85..87) ---
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 85], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 86], TILE_COIN
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 87], TILE_COIN

    ; --- Brick Group 3 (Row 7, Cols 91..95) ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 91], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 92], TILE_QBLOCK_C
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 93], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 94], TILE_BRICK
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 95], TILE_BRICK

    ; --- Final 5-Step Ascending Staircase (Cols 101..105) ---
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 101], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 102], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 102], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 103], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 103], TILE_STAIR
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 103], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 104], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 104], TILE_STAIR
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 104], TILE_STAIR
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 104], TILE_STAIR
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 105], TILE_STAIR
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 105], TILE_STAIR
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 105], TILE_STAIR
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 105], TILE_STAIR
    mov     byte [level_map_orig + 5 * LEVEL_COLS + 105], TILE_STAIR

    ; --- Goal Flagpole (Col 110, Rows 2..8) + Base Block (Row 9) ---
    mov     byte [level_map_orig + 2 * LEVEL_COLS + 110], TILE_FLAGTOP
    mov     byte [level_map_orig + 3 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 4 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 5 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 6 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 110], TILE_FLAGPOLE
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 110], TILE_STAIR

    ; --- End Castle (Cols 114..116, Rows 7..9) ---
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 114], TILE_CASTLE
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 115], TILE_CASTLE
    mov     byte [level_map_orig + 7 * LEVEL_COLS + 116], TILE_CASTLE
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 114], TILE_CASTLE
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 115], TILE_CASTLE
    mov     byte [level_map_orig + 8 * LEVEL_COLS + 116], TILE_CASTLE
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 114], TILE_CASTLE
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 115], TILE_CASTLE
    mov     byte [level_map_orig + 9 * LEVEL_COLS + 116], TILE_CASTLE

    pop     es
    pop     di
    pop     cx
    pop     bx
    pop     ax
    ret

; ============================================================================
; Procedure: ResetMap
; ============================================================================
ResetMap:
    push    cx
    push    si
    push    di
    push    ds
    push    es

    cld
    push    cs
    pop     ds
    push    cs
    pop     es
    mov     si, level_map_orig
    mov     di, level_map
    mov     cx, LEVEL_ROWS * LEVEL_COLS
    rep     movsb

    pop     es
    pop     ds
    pop     di
    pop     si
    pop     cx
    ret

; ============================================================================
; Procedure: ResetLevel / StartNewGame
; ============================================================================
ResetLevel:
    push    cx
    push    si
    push    di
    push    ds
    push    es

    cld
    push    cs
    pop     ds
    push    cs
    pop     es

    call    ResetMap

    ; Restore all enemies (types, states, positions) for the new life
    mov     si, enemies_init
    mov     di, enemies
    mov     cx, MAX_ENEMIES * ENEMY_SIZE
    rep     movsb

    mov     byte [mush_active], 0
    mov     byte [pop_coin_timer], 0
    mov     word [game_time], 300
    mov     word [sec_accum], 0

    mov     word [mario_x], 32
    mov     word [mario_y], 144
    mov     byte [mario_x_frac], 0
    mov     byte [mario_y_frac], 0
    mov     word [mario_vx], 0
    mov     word [mario_vy], 0
    mov     byte [mario_on_ground], 1
    mov     byte [mario_facing], 1
    mov     byte [mario_form], 0
    mov     byte [mario_hp], 1
    mov     byte [mario_invuln], 0
    mov     byte [stomp_grace], 0
    mov     byte [stomp_chain], 0
    mov     byte [pit_death_flag], 0
    mov     word [camera_x], 0

    pop     es
    pop     ds
    pop     di
    pop     si
    pop     cx
    ret

StartNewGame:
    mov     word [score_lo], 0
    mov     word [score_hi], 0
    mov     byte [mario_coins], 0
    mov     byte [mario_lives], 3
    call    ResetLevel
    ret

; ============================================================================
; VIDEO BUFFER & STACK-PARAMETERIZED GRAPHICS PRIMITIVES
; ============================================================================
WaitVSync:
    push    ax
    push    dx
    mov     dx, 3DAh
.wait_end:
    in      al, dx
    test    al, 08h
    jnz     .wait_end
.wait_start:
    in      al, dx
    test    al, 08h
    jz      .wait_start
    pop     dx
    pop     ax
    ret

ClearBuffer:
    push    ax
    push    cx
    push    di
    push    es

    cld
    mov     es, [buffer_seg]
    xor     di, di
    mov     ah, al
    mov     cx, (SCREEN_W * SCREEN_H) / 2
    rep     stosw

    pop     es
    pop     di
    pop     cx
    pop     ax
    ret

FlipBuffer:
    push    cx
    push    si
    push    di
    push    ds
    push    es

    cld
    mov     ax, VRAM_SEG
    mov     es, ax
    mov     ds, [buffer_seg]
    xor     si, si
    xor     di, di
    mov     cx, (SCREEN_W * SCREEN_H) / 2
    rep     movsw

    pop     es
    pop     ds
    pop     di
    pop     si
    pop     cx
    ret

PutPixel:
    push    bp
    mov     bp, sp
    push    ax
    push    bx
    push    di
    push    es

    mov     bx, [bp+8]                  ; x
    cmp     bx, 0
    jge     ._jskip_6
    jmp     .done
._jskip_6:
    cmp     bx, SCREEN_W
    jl      ._jskip_7
    jmp     .done
._jskip_7:

    mov     ax, [bp+6]                  ; y
    cmp     ax, 0
    jge     ._jskip_8
    jmp     .done
._jskip_8:
    cmp     ax, SCREEN_H
    jl      ._jskip_9
    jmp     .done
._jskip_9:

    ; offset = y * 320 + x = (y << 8) + (y << 6) + x
    shl     ax, 6
    mov     di, ax
    shl     ax, 2
    add     di, ax
    add     di, bx

    mov     es, [buffer_seg]
    mov     al, [bp+4]
    mov     [es:di], al

.done:
    pop     es
    pop     di
    pop     bx
    pop     ax
    pop     bp
    ret     6

FillRect:
    push    bp
    mov     bp, sp
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    push    es

    cld
    mov     si, [bp+12]                 ; x
    mov     bx, [bp+10]                 ; y
    mov     cx, [bp+8]                  ; w
    mov     dx, [bp+6]                  ; h

    cmp     cx, 0
    jg      ._jskip_10
    jmp     .done
._jskip_10:
    cmp     dx, 0
    jg      ._jskip_11
    jmp     .done
._jskip_11:

    ; Left clip
    cmp     si, 0
    jge     .chk_right
    add     cx, si
    xor     si, si
    cmp     cx, 0
    jg      ._jskip_12
    jmp     .done
._jskip_12:
.chk_right:
    cmp     si, SCREEN_W
    jl      ._jskip_13
    jmp     .done
._jskip_13:
    mov     ax, si
    add     ax, cx
    cmp     ax, SCREEN_W
    jle     .chk_top
    mov     cx, SCREEN_W
    sub     cx, si
    cmp     cx, 0
    jg      ._jskip_14
    jmp     .done
._jskip_14:

    ; Top clip
.chk_top:
    cmp     bx, 0
    jge     .chk_bottom
    add     dx, bx
    xor     bx, bx
    cmp     dx, 0
    jg      ._jskip_15
    jmp     .done
._jskip_15:
.chk_bottom:
    cmp     bx, SCREEN_H
    jl      ._jskip_16
    jmp     .done
._jskip_16:
    mov     ax, bx
    add     ax, dx
    cmp     ax, SCREEN_H
    jle     .draw_setup
    mov     dx, SCREEN_H
    sub     dx, bx
    cmp     dx, 0
    jg      ._jskip_17
    jmp     .done
._jskip_17:

.draw_setup:
    mov     es, [buffer_seg]
.row_loop:
    mov     ax, bx
    shl     ax, 6
    mov     di, ax
    shl     ax, 2
    add     di, ax
    add     di, si

    push    cx
    mov     al, [bp+4]
    rep     stosb
    pop     cx

    inc     bx
    dec     dx
    jz      ._jskip_18
    jmp     .row_loop
._jskip_18:

.done:
    pop     es
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    pop     bp
    ret     10

DrawRectBorder:
    push    bp
    mov     bp, sp
    push    ax
    push    bx

    ; Top edge
    push    word [bp+12]
    push    word [bp+10]
    push    word [bp+8]
    push    1
    push    word [bp+4]
    call    FillRect

    ; Bottom edge
    mov     ax, [bp+10]
    add     ax, [bp+6]
    dec     ax
    push    word [bp+12]
    push    ax
    push    word [bp+8]
    push    1
    push    word [bp+4]
    call    FillRect

    ; Left edge
    push    word [bp+12]
    push    word [bp+10]
    push    1
    push    word [bp+6]
    push    word [bp+4]
    call    FillRect

    ; Right edge
    mov     ax, [bp+12]
    add     ax, [bp+8]
    dec     ax
    push    ax
    push    word [bp+10]
    push    1
    push    word [bp+6]
    push    word [bp+4]
    call    FillRect

    pop     bx
    pop     ax
    pop     bp
    ret     10

DrawSprite:
    push    bp
    mov     bp, sp
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    push    es

    mov     es, [buffer_seg]
    mov     si, [bp+6]                  ; Sprite bitmap address
    xor     dx, dx                      ; DX = row index (0..height-1)

.row_loop:
    cmp     dx, [bp+8]
    jl      ._jskip_19
    jmp     .done
._jskip_19:

    mov     bx, [bp+10]
    add     bx, dx                      ; BX = screen_y
    xor     ax, ax
    test    word [bp+4], 02h
    jz      .chk_min_y
    mov     ax, HUD_HEIGHT
.chk_min_y:
    cmp     bx, ax
    jge     ._jskip_20
    jmp     .next_row
._jskip_20:
    cmp     bx, SCREEN_H
    jl      ._jskip_21
    jmp     .done
._jskip_21:

    ; DI = screen_y * 320
    mov     ax, bx
    shl     ax, 6
    mov     di, ax
    shl     ax, 2
    add     di, ax

    xor     cx, cx                      ; CX = col index (0..15)
.col_loop:
    cmp     cx, 16
    jl      ._jskip_22
    jmp     .next_row
._jskip_22:

    mov     bx, cx
    test    word [bp+4], 01h
    jz      .read_px
    mov     bx, 15
    sub     bx, cx
.read_px:
    mov     al, [si + bx]
    cmp     al, 0
    je      .next_col

    mov     bx, [bp+12]
    add     bx, cx                      ; BX = screen_x
    cmp     bx, 0
    jl      .next_col
    cmp     bx, SCREEN_W
    jge     .next_col

    mov     [es:di + bx], al

.next_col:
    inc     cx
    jmp     .col_loop

.next_row:
    add     si, 16
    inc     dx
    jmp     .row_loop

.done:
    pop     es
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    pop     bp
    ret     10

; ============================================================================
; TEXT & NUMBER RENDERING (8x8 Bitmap Font in Frame Buffer, Zero Flicker)
; ============================================================================
DrawChar:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    push    es

    cmp     al, 32
    jge     ._jskip_23
    jmp     .done
._jskip_23:
    cmp     al, 90
    jle     ._jskip_24
    jmp     .done
._jskip_24:

    sub     al, 32
    xor     ah, ah
    shl     ax, 3
    mov     si, font_8x8
    add     si, ax

    mov     es, [buffer_seg]
    mov     ch, 8

.row_loop:
    cmp     dx, 0
    jge     ._jskip_25
    jmp     .next_row
._jskip_25:
    cmp     dx, SCREEN_H
    jl      ._jskip_26
    jmp     .done
._jskip_26:

    mov     ax, dx
    shl     ax, 6
    mov     di, ax
    shl     ax, 2
    add     di, ax

    mov     ah, [si]
    push    bx
    push    dx
    mov     dl, 8

.bit_loop:
    test    ah, 80h
    jz      .skip_px
    cmp     bx, 0
    jl      .skip_px
    cmp     bx, SCREEN_W
    jge     .skip_px
    mov     [es:di + bx], cl
.skip_px:
    shl     ah, 1
    inc     bx
    dec     dl
    jnz     .bit_loop

    pop     dx
    pop     bx

.next_row:
    inc     si
    inc     dx
    dec     ch
    jz      ._jskip_27
    jmp     .row_loop
._jskip_27:

.done:
    pop     es
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

DrawString:
    push    ax
    push    bx
    push    si

    cld
.loop:
    lodsb
    cmp     al, 0
    je      .done
    call    DrawChar
    add     bx, 8
    jmp     .loop

.done:
    pop     si
    pop     bx
    pop     ax
    ret

DrawBigString:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di

    cld
.char_loop:
    lodsb
    cmp     al, 0
    jne     ._jskip_28
    jmp     .done
._jskip_28:
    cmp     al, 32
    jne     ._jskip_29
    jmp     .advance_char
._jskip_29:

    sub     al, 32
    xor     ah, ah
    shl     ax, 3
    mov     di, font_8x8
    add     di, ax

    push    dx
    mov     ch, 8
.r_loop:
    mov     ah, [di]
    push    bx
    push    cx
    mov     cl, 8
.c_loop:
    test    ah, 80h
    jz      .no_dot
    pop     cx
    push    cx
    push    bx
    push    dx
    push    2
    push    2
    xor     ch, ch
    push    cx
    call    FillRect
.no_dot:
    shl     ah, 1
    add     bx, 2
    dec     cl
    jz      ._jskip_30
    jmp     .c_loop
._jskip_30:
    pop     cx
    pop     bx

    inc     di
    add     dx, 2
    dec     ch
    jz      ._jskip_31
    jmp     .r_loop
._jskip_31:
    pop     dx

.advance_char:
    add     bx, 16
    jmp     .char_loop

.done:
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

WordToDecStr:
    push    ax
    push    bx
    push    cx
    push    dx
    push    di

    mov     cx, 6
    mov     bx, 10
.push_loop:
    xor     dx, dx
    div     bx
    add     dl, '0'
    push    dx
    loop    .push_loop

    mov     di, num_buf
    mov     cx, 6
.pop_loop:
    pop     dx
    mov     [di], dl
    inc     di
    loop    .pop_loop

    pop     di
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

DWordToDecStr:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di

    mov     si, dx                      ; High word
    mov     di, ax                      ; Low word
    mov     cx, 6
    mov     bx, 10

.div32_loop:
    mov     ax, si
    xor     dx, dx
    div     bx
    mov     si, ax

    mov     ax, di
    div     bx
    mov     di, ax

    add     dl, '0'
    push    dx
    loop    .div32_loop

    mov     di, num_buf
    mov     cx, 6
.pop32_loop:
    pop     dx
    mov     [di], dl
    inc     di
    loop    .pop32_loop

    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

AddScore:
    push    bp
    mov     bp, sp
    push    ax

    mov     ax, [bp+4]
    add     [score_lo], ax
    adc     word [score_hi], 0

    ; Clamp to 999,999 = 000Fh:423Fh
    cmp     word [score_hi], 000Fh
    jb      .done
    ja      .clamp
    cmp     word [score_lo], 423Fh
    jbe     .done
.clamp:
    mov     word [score_hi], 000Fh
    mov     word [score_lo], 423Fh

.done:
    pop     ax
    pop     bp
    ret     2

AwardCoin:
    inc     byte [mario_coins]
    cmp     byte [mario_coins], 100
    jl      .done
    mov     byte [mario_coins], 0
    cmp     byte [mario_lives], 99
    jge     .done
    inc     byte [mario_lives]
    push    ax
    push    bx
    mov     ax, 950
    mov     bl, 4
    call    PlayTone
    pop     bx
    pop     ax
.done:
    ret

; ============================================================================
; TILE LOOKUP & COLLISION HELPERS
; ============================================================================
GetTile:
    push    bp
    mov     bp, sp
    push    dx

    mov     cx, [bp+4]                  ; world_y
    cmp     cx, HUD_HEIGHT
    jge     ._jskip_32
    jmp     .empty
._jskip_32:
    shr     cx, 4
    cmp     cx, LEVEL_ROWS
    jl      ._jskip_33
    jmp     .empty
._jskip_33:

    mov     bx, [bp+6]                  ; world_x
    cmp     bx, 0
    jge     ._jskip_34
    jmp     .empty
._jskip_34:
    shr     bx, 4
    cmp     bx, LEVEL_COLS
    jge     .empty

    mov     ax, cx
    mov     dx, LEVEL_COLS
    mul     dx
    add     ax, bx
    push    bx
    mov     bx, ax
    mov     al, [level_map + bx]
    pop     bx
    jmp     .done

.empty:
    xor     al, al
    xor     bx, bx
    xor     cx, cx

.done:
    pop     dx
    pop     bp
    ret     4

IsTileSolid:
    cmp     al, TILE_EMPTY
    je      .not_solid
    cmp     al, TILE_COIN
    je      .not_solid
    cmp     al, TILE_FLAGPOLE
    je      .not_solid
    cmp     al, TILE_FLAGTOP
    je      .not_solid
    cmp     al, TILE_CASTLE
    je      .not_solid
    stc
    ret
.not_solid:
    clc
    ret

GetMarioHeight:
    mov     ax, SMALL_MARIO_H
    cmp     byte [mario_hp], 2
    jne     .done
    mov     ax, SUPER_MARIO_H
.done:
    ret

; ============================================================================
; STATE HANDLERS
; ============================================================================
DoStateTitle:
    ; ESC -> EXIT
    cmp     byte [key_state + KEY_ESC], 1
    jne     .chk_up
    mov     byte [game_state], STATE_EXIT
    ret

.chk_up:
    mov     al, [key_state + KEY_UP]
    or      al, [key_state + KEY_W]
    cmp     al, 1
    jne     .rel_up
    cmp     byte [lock_up], 1
    je      .chk_down
    mov     byte [lock_up], 1
    mov     byte [menu_choice], 0
    mov     ax, 1800
    mov     bl, 1
    call    PlayTone
    jmp     .chk_down
.rel_up:
    mov     byte [lock_up], 0

.chk_down:
    mov     al, [key_state + KEY_DOWN]
    or      al, [key_state + KEY_S]
    cmp     al, 1
    jne     .rel_down
    cmp     byte [lock_down], 1
    je      .chk_enter
    mov     byte [lock_down], 1
    mov     byte [menu_choice], 1
    mov     ax, 1800
    mov     bl, 1
    call    PlayTone
    jmp     .chk_enter
.rel_down:
    mov     byte [lock_down], 0

.chk_enter:
    cmp     byte [key_state + KEY_ENTER], 1
    je      ._jskip_35
    jmp     .rel_enter
._jskip_35:
    cmp     byte [lock_enter], 1
    jne     ._jskip_36
    jmp     .render
._jskip_36:
    mov     byte [lock_enter], 1

    cmp     byte [menu_choice], 0
    je      .start_game
    mov     byte [game_state], STATE_EXIT
    ret

.start_game:
    call    StartNewGame
    mov     byte [game_state], STATE_PLAYING
    mov     ax, 1400
    mov     bl, 3
    call    PlayTone
    jmp     .render
.rel_enter:
    mov     byte [lock_enter], 0

.render:
    call    RenderTitle
    ret

DoStatePaused:
    cmp     byte [key_state + KEY_ESC], 1
    jne     .chk_p
    mov     byte [game_state], STATE_TITLE
    ret

.chk_p:
    cmp     byte [key_state + KEY_P], 1
    jne     .rel_p
    cmp     byte [lock_p], 1
    je      .render
    mov     byte [lock_p], 1
    mov     byte [game_state], STATE_PLAYING
    jmp     .render
.rel_p:
    mov     byte [lock_p], 0

.render:
    call    RenderPaused
    ret

DoStateDying:
    inc     word [state_timer]

    ; Pit death skips upward hop; enemy/time death hops up first 8 ticks
    cmp     byte [pit_death_flag], 1
    je      .fall_down
    cmp     word [state_timer], 8
    jg      .fall_down
    sub     word [mario_y], 5
    jmp     .render

.fall_down:
    add     word [mario_y], 6
    cmp     word [mario_y], SCREEN_H + 16
    jge     ._jskip_37
    jmp     .render
._jskip_37:

    ; Animation complete -> decrement lives
    dec     byte [mario_lives]
    cmp     byte [mario_lives], 0
    jg      .to_life_lost

    mov     byte [game_state], STATE_GAMEOVER
    mov     byte [lock_enter], 1
    call    RenderGameOver
    ret

.to_life_lost:
    mov     word [state_timer], 36      ; ~2 seconds at 18.2 Hz
    mov     byte [game_state], STATE_LIFE_LOST
    call    RenderLifeLost
    ret

.render:
    call    RenderPlaying
    ret

DoStateLifeLost:
    call    RenderLifeLost
    dec     word [state_timer]
    jnz     .done
    call    ResetLevel
    mov     byte [game_state], STATE_PLAYING
.done:
    ret

DoStateWinSeq:
    cmp     byte [win_phase], 0
    je      ._jskip_38
    jmp     .phase_walk
._jskip_38:

    ; Phase 0: Slide down pole to ground (y_feet = 160)
    call    GetMarioHeight
    mov     bx, 160
    sub     bx, ax
    add     word [mario_y], 4
    cmp     word [mario_y], bx
    jge     ._jskip_39
    jmp     .render
._jskip_39:
    mov     [mario_y], bx
    mov     byte [win_phase], 1
    mov     word [state_timer], 18
    jmp     .render

.phase_walk:
    inc     word [mario_x]
    dec     word [state_timer]
    jz      ._jskip_40
    jmp     .render
._jskip_40:

    ; Compute time bonus = game_time * 50 and add to 32-bit score
    mov     ax, [game_time]
    mov     bx, 50
    mul     bx
    mov     [time_bonus], ax
    push    ax
    call    AddScore

    mov     ax, [score_lo]
    mov     [final_score_lo], ax
    mov     ax, [score_hi]
    mov     [final_score_hi], ax

    mov     byte [lock_enter], 1
    mov     byte [game_state], STATE_COMPLETE
    call    RenderComplete
    ret

.render:
    call    RenderPlaying
    ret

DoStateComplete:
    call    RenderComplete
    jmp     CheckEndScreenKeys

DoStateGameOver:
    call    RenderGameOver

CheckEndScreenKeys:
    cmp     byte [key_state + KEY_ESC], 1
    jne     .chk_ent
    mov     byte [game_state], STATE_TITLE
    mov     byte [lock_enter], 1
    ret

.chk_ent:
    cmp     byte [key_state + KEY_ENTER], 1
    jne     .rel_ent
    cmp     byte [lock_enter], 1
    je      .done
    mov     byte [lock_enter], 1
    mov     byte [game_state], STATE_TITLE
    ret
.rel_ent:
    mov     byte [lock_enter], 0
.done:
    ret

; ============================================================================
; Procedure: DoStatePlaying
; ============================================================================
DoStatePlaying:
    ; ESC -> Return to Title
    cmp     byte [key_state + KEY_ESC], 1
    jne     .chk_pause
    mov     byte [game_state], STATE_TITLE
    ret

.chk_pause:
    cmp     byte [key_state + KEY_P], 1
    jne     .rel_pause
    cmp     byte [lock_p], 1
    je      .chk_debug
    mov     byte [lock_p], 1
    mov     byte [game_state], STATE_PAUSED
    ret
.rel_pause:
    mov     byte [lock_p], 0

.chk_debug:
    cmp     byte [key_state + KEY_F1], 1
    jne     .chk_f2
    mov     word [game_time], 5
.chk_f2:
    cmp     byte [key_state + KEY_F2], 1
    jne     .chk_f3
    mov     byte [mario_coins], 99
.chk_f3:
    cmp     byte [key_state + KEY_F3], 1
    je      ._jskip_41
    jmp     .rel_f3
._jskip_41:
    cmp     byte [lock_debug], 1
    jne     ._jskip_42
    jmp     .update_mario
._jskip_42:
    mov     byte [lock_debug], 1
    cmp     byte [mario_hp], 1
    jne     .shrink_dbg
    sub     word [mario_y], GROW_DELTA_H
    mov     byte [mario_hp], 2
    mov     byte [mario_form], 1
    jmp     .update_mario
.shrink_dbg:
    add     word [mario_y], GROW_DELTA_H
    mov     byte [mario_hp], 1
    mov     byte [mario_form], 0
    jmp     .update_mario
.rel_f3:
    mov     byte [lock_debug], 0

.update_mario:
    call    UpdateMarioPhysics
    cmp     byte [game_state], STATE_PLAYING
    je      ._jskip_alive1
    ret
._jskip_alive1:

    call    UpdateMushroom
    call    UpdateEnemies
    cmp     byte [game_state], STATE_PLAYING
    je      ._jskip_alive2
    ret
._jskip_alive2:

    call    CheckMapCoins

    ; Decrement pop-up coin animation timer
    cmp     byte [pop_coin_timer], 0
    je      .upd_invuln
    dec     byte [pop_coin_timer]
    sub     word [pop_coin_y], 2

.upd_invuln:
    cmp     byte [mario_invuln], 0
    je      .upd_stomp_grace
    dec     byte [mario_invuln]

.upd_stomp_grace:
    cmp     byte [stomp_grace], 0
    je      .upd_clock
    dec     byte [stomp_grace]

.upd_clock:
    ; 1-second timer derived from 18.2065 Hz INT 1Ch ticks
    add     word [sec_accum], 100
    cmp     word [sec_accum], 1821
    jl      .chk_pit_flag
    sub     word [sec_accum], 1821
    cmp     word [game_time], 0
    je      .chk_pit_flag
    dec     word [game_time]
    jnz     .chk_pit_flag
    ; Time reached 0 -> Mario dies
    mov     byte [pit_death_flag], 0
    call    TriggerDeath
    ret

.chk_pit_flag:
    ; Pit death check (feet below bottom of playable screen y >= 192)
    cmp     word [mario_y], 192
    jl      .chk_flagpole
    mov     byte [pit_death_flag], 1
    call    TriggerDeath
    ret

.chk_flagpole:
    ; Flagpole collision at column 110 (world_x = 1760)
    mov     ax, [mario_x]
    add     ax, 13
    cmp     ax, 110 * TILE_SIZE + 4
    jl      .upd_cam
    call    TriggerWinSequence
    ret

.upd_cam:
    call    UpdateCamera
    call    RenderPlaying
    ret

; ============================================================================
; MARIO PHYSICS & TILE COLLISION
; ============================================================================
UpdateMarioPhysics:
    push    ax
    push    bx
    push    cx
    push    dx

    ; Determine max horizontal speed (Walk vs Left Shift Run)
    mov     dx, MAX_WALK_VX
    cmp     byte [key_state + KEY_LSHIFT], 1
    jne     .chk_horiz
    mov     dx, MAX_RUN_VX

.chk_horiz:
    mov     al, [key_state + KEY_LEFT]
    or      al, [key_state + KEY_A]
    mov     ah, [key_state + KEY_RIGHT]
    or      ah, [key_state + KEY_D]

    cmp     al, 1
    jne     ._jskip_43
    jmp     .accel_left
._jskip_43:
    cmp     ah, 1
    jne     ._jskip_44
    jmp     .accel_right
._jskip_44:

    ; No direction key -> apply friction toward 0
    mov     ax, [mario_vx]
    cmp     ax, 0
    jne     ._jskip_45
    jmp     .chk_jump
._jskip_45:
    jg      .fric_pos
    add     ax, FRICTION
    cmp     ax, 0
    jge     ._jskip_46
    jmp     .store_vx
._jskip_46:
    xor     ax, ax
    jmp     .store_vx
.fric_pos:
    sub     ax, FRICTION
    cmp     ax, 0
    jle     ._jskip_47
    jmp     .store_vx
._jskip_47:
    xor     ax, ax
    jmp     .store_vx

.accel_left:
    mov     byte [mario_facing], 0
    mov     ax, [mario_vx]
    sub     ax, WALK_ACCEL
    neg     dx
    cmp     ax, dx
    jge     .store_vx
    mov     ax, dx
    jmp     .store_vx

.accel_right:
    mov     byte [mario_facing], 1
    mov     ax, [mario_vx]
    add     ax, WALK_ACCEL
    cmp     ax, dx
    jle     .store_vx
    mov     ax, dx

.store_vx:
    mov     [mario_vx], ax

.chk_jump:
    mov     al, [key_state + KEY_SPACE]
    or      al, [key_state + KEY_W]
    or      al, [key_state + KEY_UP]
    jnz     ._jskip_48
    jmp     .jump_released
._jskip_48:

    cmp     byte [lock_jump], 1
    jne     ._jskip_49
    jmp     .apply_x
._jskip_49:
    cmp     byte [mario_on_ground], 1
    je      ._jskip_50
    jmp     .apply_x
._jskip_50:

    mov     byte [lock_jump], 1
    mov     word [mario_vy], JUMP_VEL_FP
    mov     byte [mario_on_ground], 0
    mov     ax, 2100
    mov     bl, 2
    call    PlayTone
    jmp     .apply_x

.jump_released:
    mov     byte [lock_jump], 0
    ; Variable jump height: cut upward velocity if jump released early
    cmp     word [mario_vy], JUMP_CUT_FP
    jge     .apply_x
    mov     word [mario_vy], JUMP_CUT_FP

.apply_x:
    ; Integrate 8.8 fixed-point X
    mov     ax, [mario_vx]
    add     [mario_x_frac], al
    mov     bl, ah
    mov     al, bl
    cbw
    adc     [mario_x], ax

    ; Clamp to camera left wall and level right edge
    mov     ax, [camera_x]
    cmp     [mario_x], ax
    jge     .chk_max_x
    mov     [mario_x], ax
    mov     word [mario_vx], 0
.chk_max_x:
    cmp     word [mario_x], (LEVEL_COLS - 2) * TILE_SIZE
    jle     .resolve_x
    mov     word [mario_x], (LEVEL_COLS - 2) * TILE_SIZE
    mov     word [mario_vx], 0

.resolve_x:
    call    ResolveHorizCollision

    ; Integrate 8.8 fixed-point Y with gravity
    mov     ax, [mario_vy]
    add     ax, GRAVITY_FP
    cmp     ax, MAX_FALL_FP
    jle     .store_vy
    mov     ax, MAX_FALL_FP
.store_vy:
    mov     [mario_vy], ax

    add     [mario_y_frac], al
    mov     bl, ah
    mov     al, bl
    cbw
    adc     [mario_y], ax

    cmp     word [mario_y], HUD_HEIGHT
    jge     .resolve_y
    mov     word [mario_y], HUD_HEIGHT
    mov     word [mario_vy], 0

.resolve_y:
    mov     byte [mario_on_ground], 0
    call    ResolveVertCollision

    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

ResolveHorizCollision:
    push    ax
    push    bx
    push    cx
    push    dx

    call    GetMarioHeight
    mov     dx, ax                      ; DX = SMALL_MARIO_H or SUPER_MARIO_H

    mov     ax, [mario_vx]
    cmp     ax, 0
    jne     ._jskip_51
    jmp     .done
._jskip_51:
    jge     ._jskip_52
    jmp     .moving_left
._jskip_52:

.moving_right:
    mov     ax, [mario_x]
    add     ax, 13
    mov     bx, [mario_y]
    add     bx, 2
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     ._jskip_53
    jmp     .snap_left
._jskip_53:

    mov     ax, [mario_x]
    add     ax, 13
    mov     bx, [mario_y]
    add     bx, dx
    sub     bx, 3
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     ._jskip_54
    jmp     .snap_left
._jskip_54:

    cmp     dx, SUPER_MARIO_H
    je      ._jskip_55
    jmp     .done
._jskip_55:
    mov     ax, [mario_x]
    add     ax, 13
    mov     bx, [mario_y]
    add     bx, 12
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jc      ._jskip_56
    jmp     .done
._jskip_56:

.snap_left:
    shl     bx, 4
    sub     bx, 14
    mov     [mario_x], bx
    mov     word [mario_vx], 0
    jmp     .done

.moving_left:
    mov     ax, [mario_x]
    add     ax, 2
    mov     bx, [mario_y]
    add     bx, 2
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     ._jskip_57
    jmp     .snap_right
._jskip_57:

    mov     ax, [mario_x]
    add     ax, 2
    mov     bx, [mario_y]
    add     bx, dx
    sub     bx, 3
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     ._jskip_58
    jmp     .snap_right
._jskip_58:

    cmp     dx, SUPER_MARIO_H
    je      ._jskip_59
    jmp     .done
._jskip_59:
    mov     ax, [mario_x]
    add     ax, 2
    mov     bx, [mario_y]
    add     bx, 12
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     .done

.snap_right:
    inc     bx
    shl     bx, 4
    sub     bx, 2
    mov     [mario_x], bx
    mov     word [mario_vx], 0

.done:
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

ResolveVertCollision:
    push    ax
    push    bx
    push    cx
    push    dx

    call    GetMarioHeight
    mov     dx, ax                      ; DX = SMALL_MARIO_H or SUPER_MARIO_H

    cmp     word [mario_vy], 0
    jge     ._jskip_60
    jmp     .moving_up
._jskip_60:

.moving_down:
    mov     ax, [mario_x]
    add     ax, 3
    mov     bx, [mario_y]
    add     bx, dx
    dec     bx
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     ._jskip_61
    jmp     .land
._jskip_61:

    mov     ax, [mario_x]
    add     ax, 12
    mov     bx, [mario_y]
    add     bx, dx
    dec     bx
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jc      ._jskip_62
    jmp     .done
._jskip_62:

.land:
    shl     cx, 4
    sub     cx, dx
    mov     [mario_y], cx
    mov     word [mario_vy], 0
    mov     byte [mario_on_ground], 1
    mov     byte [stomp_chain], 0
    jmp     .done

.moving_up:
    ; Head hit uses horizontal center of Mario's head
    mov     ax, [mario_x]
    add     ax, 8
    push    ax
    push    word [mario_y]
    call    GetTile
    call    IsTileSolid
    jc      ._jskip_63
    jmp     .done
._jskip_63:

    ; Compute level_map index = CX * 120 + BX
    push    ax
    push    bx
    push    cx
    mov     ax, cx
    mov     dx, LEVEL_COLS
    mul     dx
    add     ax, bx
    mov     di, ax
    pop     cx
    pop     bx
    pop     ax

    cmp     al, TILE_QBLOCK_C
    je      .hit_q_coin
    cmp     al, TILE_QBLOCK_M
    jne     ._jskip_64
    jmp     .hit_q_mush
._jskip_64:
    cmp     al, TILE_BRICK
    jne     ._jskip_65
    jmp     .hit_brick
._jskip_65:
    jmp     .head_stop

.hit_q_coin:
    mov     byte [level_map + di], TILE_USED
    call    AwardCoin
    push    200
    call    AddScore
    ; Spawn floating coin pop visual
    mov     ax, bx
    shl     ax, 4
    mov     [pop_coin_x], ax
    mov     ax, cx
    dec     ax
    shl     ax, 4
    mov     [pop_coin_y], ax
    mov     byte [pop_coin_timer], 10
    mov     ax, 1100
    mov     bl, 2
    call    PlayTone
    jmp     .head_stop

.hit_q_mush:
    mov     byte [level_map + di], TILE_USED
    mov     byte [mush_active], 1
    mov     byte [mush_dir], 1
    mov     ax, bx
    shl     ax, 4
    mov     [mush_x], ax
    mov     ax, cx
    dec     ax
    shl     ax, 4
    mov     [mush_y], ax
    mov     word [mush_vy], 0
    mov     ax, 1300
    mov     bl, 3
    call    PlayTone
    jmp     .head_stop

.hit_brick:
    cmp     byte [mario_hp], 2
    jne     .bump_small
    ; Super Mario breaks brick (+50 pts)
    mov     byte [level_map + di], TILE_EMPTY
    push    50
    call    AddScore
    mov     ax, 3200
    mov     bl, 2
    call    PlayTone
    jmp     .head_stop
.bump_small:
    mov     ax, 4200
    mov     bl, 1
    call    PlayTone

.head_stop:
    inc     cx
    shl     cx, 4
    mov     [mario_y], cx
    mov     word [mario_vy], 0

.done:
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

; ============================================================================
; COINS, MUSHROOM POWER-UP, ENEMIES & SHELLS
; ============================================================================
CheckMapCoins:
    push    ax
    push    bx
    push    cx
    push    dx

    call    GetMarioHeight
    mov     dx, ax

    ; Check center-top and center-bottom of Mario for TILE_COIN
    mov     ax, [mario_x]
    add     ax, 8
    mov     bx, [mario_y]
    add     bx, 6
    push    ax
    push    bx
    call    GetTile
    cmp     al, TILE_COIN
    jne     ._jskip_66
    jmp     .collect
._jskip_66:

    mov     ax, [mario_x]
    add     ax, 8
    mov     bx, [mario_y]
    add     bx, dx
    sub     bx, 6
    push    ax
    push    bx
    call    GetTile
    cmp     al, TILE_COIN
    je      ._jskip_67
    jmp     .done
._jskip_67:

.collect:
    mov     ax, cx
    mov     dx, LEVEL_COLS
    mul     dx
    add     ax, bx
    mov     bx, ax
    mov     byte [level_map + bx], TILE_EMPTY

    call    AwardCoin
    push    200
    call    AddScore
    mov     ax, 1150
    mov     bl, 2
    call    PlayTone

.done:
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

UpdateMushroom:
    cmp     byte [mush_active], 1
    je      ._jskip_68
    jmp     .done
._jskip_68:

    push    ax
    push    bx
    push    cx
    push    dx

    ; Move horizontally (1 px/tick)
    mov     al, [mush_dir]
    cbw
    add     [mush_x], ax

    ; Wall check
    mov     ax, [mush_x]
    cmp     byte [mush_dir], 1
    jne     .chk_wall_l
    add     ax, 15
.chk_wall_l:
    mov     bx, [mush_y]
    add     bx, 8
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     .apply_grav
    neg     byte [mush_dir]

.apply_grav:
    add     word [mush_y], 3
    mov     ax, [mush_x]
    add     ax, 8
    mov     bx, [mush_y]
    add     bx, 15
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     .chk_bounds
    shl     cx, 4
    sub     cx, 16
    mov     [mush_y], cx

.chk_bounds:
    cmp     word [mush_y], 192
    jl      ._jskip_69
    jmp     .despawn
._jskip_69:
    mov     ax, [camera_x]
    sub     ax, 32
    cmp     [mush_x], ax
    jge     ._jskip_70
    jmp     .despawn
._jskip_70:

    ; Check overlap with Mario
    mov     ax, [mario_x]
    sub     ax, [mush_x]
    cmp     ax, 14
    jle     ._jskip_71
    jmp     .pop_done
._jskip_71:
    cmp     ax, -14
    jge     ._jskip_72
    jmp     .pop_done
._jskip_72:

    call    GetMarioHeight
    mov     dx, ax
    mov     ax, [mario_y]
    add     ax, dx
    cmp     ax, [mush_y]
    jge     ._jskip_73
    jmp     .pop_done
._jskip_73:
    mov     ax, [mush_y]
    add     ax, 16
    cmp     ax, [mario_y]
    jge     ._jskip_74
    jmp     .pop_done
._jskip_74:

    ; Collected Mushroom! (+1000 pts, Small -> Super 16x24 with feet fixed)
    mov     byte [mush_active], 0
    push    1000
    call    AddScore
    mov     ax, 900
    mov     bl, 4
    call    PlayTone

    cmp     byte [mario_hp], 1
    jne     .pop_done
    sub     word [mario_y], GROW_DELTA_H
    mov     byte [mario_hp], 2
    mov     byte [mario_form], 1
    jmp     .pop_done

.despawn:
    mov     byte [mush_active], 0

.pop_done:
    pop     dx
    pop     cx
    pop     bx
    pop     ax
.done:
    ret

; ============================================================================
; Procedure: UpdateEnemies
; Purpose:   Updates Goombas, Koopa Troopas, and Shells without corrupting CX.
; ============================================================================
UpdateEnemies:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di

    mov     si, enemies
    mov     cx, MAX_ENEMIES

.enemy_loop:
    cmp     byte [si], ETYPE_NONE
    jne     .active
    jmp     .next_enemy

.active:
    ; Despawn if fallen into pit or far left of camera
    cmp     word [si+6], 192
    jge     .remove_enemy
    mov     ax, [camera_x]
    sub     ax, 32
    cmp     [si+4], ax
    jge     .chk_wait
.remove_enemy:
    mov     byte [si], ETYPE_NONE
    jmp     .next_enemy

.chk_wait:
    ; Activate when within 1 tile (16px) of screen right edge
    cmp     byte [si+1], ESTATE_WAIT
    jne     .chk_flat
    mov     ax, [camera_x]
    add     ax, SCREEN_W + 16
    cmp     [si+4], ax
    jle     ._jskip_75
    jmp     .next_enemy
._jskip_75:
    mov     byte [si+1], ESTATE_WALK

.chk_flat:
    ; Flattened Goomba: count down display timer and never hurt Mario
    cmp     byte [si+1], ESTATE_FLAT
    jne     .chk_shell_idle
    dec     byte [si+3]
    jz      ._jskip_76
    jmp     .next_enemy
._jskip_76:
    mov     byte [si], ETYPE_NONE
    jmp     .next_enemy

.chk_shell_idle:
    cmp     byte [si+1], ESTATE_SHELL
    jne     .move_enemy
    cmp     byte [si+3], 0
    jne     ._jskip_77
    jmp     .chk_mario_overlap
._jskip_77:
    dec     byte [si+3]
    jmp     .chk_mario_overlap

.move_enemy:
    ; Decrement shell-kick grace timer once per frame
    cmp     byte [si+1], ESTATE_SLIDE
    jne     .calc_speed
    cmp     byte [si+3], 0
    je      .calc_speed
    dec     byte [si+3]

.calc_speed:
    ; Determine horizontal step: Goomba=0.5px, Koopa=0.75px, SlideShell=3px
    xor     dx, dx
    cmp     byte [si+1], ESTATE_SLIDE
    jne     .walk_speed
    mov     dx, 3
    jmp     .apply_step
.walk_speed:
    cmp     byte [si], ETYPE_KOOPA
    je      .koopa_spd
    ; Goomba: move 1px on even ticks
    test    byte [anim_tick], 1
    jz      ._jskip_78
    jmp     .chk_gravity
._jskip_78:
    mov     dx, 1
    jmp     .apply_step
.koopa_spd:
    ; Koopa: move 1px on 3 of every 4 ticks
    mov     al, [anim_tick]
    and     al, 3
    cmp     al, 3
    jne     ._jskip_79
    jmp     .chk_gravity
._jskip_79:
    mov     dx, 1

.apply_step:
    cmp     byte [si+2], 1
    je      .step_right
    sub     [si+4], dx
    jmp     .chk_wall
.step_right:
    add     [si+4], dx

.chk_wall:
    push    cx                          ; Preserve enemy loop counter CX!
    mov     ax, [si+4]
    cmp     byte [si+2], 1
    jne     .wall_left
    add     ax, 15
.wall_left:
    mov     bx, [si+6]
    add     bx, 8
    push    ax
    push    bx
    call    GetTile
    pop     cx                          ; Restore enemy loop counter CX!
    call    IsTileSolid
    jnc     .chk_ledge
    neg     byte [si+2]
    jmp     .chk_gravity

.chk_ledge:
    ; Koopa Troopas turn around at platform ledges
    cmp     byte [si], ETYPE_KOOPA
    je      ._jskip_80
    jmp     .chk_gravity
._jskip_80:
    cmp     byte [si+1], ESTATE_WALK
    je      ._jskip_81
    jmp     .chk_gravity
._jskip_81:

    push    cx                          ; Preserve enemy loop counter CX!
    mov     ax, [si+4]
    cmp     byte [si+2], 1
    jne     .ledge_left
    add     ax, 15
.ledge_left:
    mov     bx, [si+6]
    add     bx, 18
    push    ax
    push    bx
    call    GetTile
    pop     cx                          ; Restore enemy loop counter CX!
    call    IsTileSolid
    jc      .chk_gravity
    neg     byte [si+2]

.chk_gravity:
    add     word [si+6], 3
    push    cx                          ; Preserve enemy loop counter CX!
    mov     ax, [si+4]
    add     ax, 8
    mov     bx, [si+6]
    add     bx, 15
    push    ax
    push    bx
    call    GetTile
    call    IsTileSolid
    jnc     .grav_done
    shl     cx, 4
    sub     cx, 16
    mov     [si+6], cx
.grav_done:
    pop     cx                          ; Always restore enemy loop counter CX!

.chk_shell_kills:
    ; If sliding shell, defeat any other Goomba/Koopa it touches (+500 each)
    cmp     byte [si+1], ESTATE_SLIDE
    je      ._jskip_82
    jmp     .chk_mario_overlap
._jskip_82:

    push    cx
    mov     di, enemies
    mov     cx, MAX_ENEMIES
.shell_hit_loop:
    cmp     di, si
    jne     ._jskip_83
    jmp     .next_target
._jskip_83:
    cmp     byte [di], ETYPE_NONE
    jne     ._jskip_84
    jmp     .next_target
._jskip_84:
    cmp     byte [di+1], ESTATE_FLAT
    jne     ._jskip_85
    jmp     .next_target
._jskip_85:

    mov     ax, [si+4]
    sub     ax, [di+4]
    cmp     ax, 14
    jle     ._jskip_86
    jmp     .next_target
._jskip_86:
    cmp     ax, -14
    jge     ._jskip_87
    jmp     .next_target
._jskip_87:

    mov     ax, [si+6]
    sub     ax, [di+6]
    cmp     ax, 14
    jg      .next_target
    cmp     ax, -14
    jl      .next_target

    mov     byte [di], ETYPE_NONE
    push    500
    call    AddScore
    mov     ax, 1500
    mov     bl, 2
    call    PlayTone

.next_target:
    add     di, ENEMY_SIZE
    dec     cx
    jz      ._lskip_88
    jmp     .shell_hit_loop
._lskip_88:
    pop     cx

.chk_mario_overlap:
    ; Ignore flattened Goombas completely
    cmp     byte [si+1], ESTATE_FLAT
    jne     ._jskip_not_flat
    jmp     .next_enemy
._jskip_not_flat:

    ; AABB overlap check between Mario and Enemy
    mov     ax, [mario_x]
    sub     ax, [si+4]
    cmp     ax, 13
    jle     ._jskip_89
    jmp     .next_enemy
._jskip_89:
    cmp     ax, -13
    jge     ._jskip_90
    jmp     .next_enemy
._jskip_90:

    call    GetMarioHeight
    mov     dx, ax                      ; Mario height (16 or 24)
    mov     ax, [mario_y]
    add     ax, dx
    cmp     ax, [si+6]
    jge     ._jskip_91
    jmp     .next_enemy
._jskip_91:
    mov     ax, [si+6]
    add     ax, 15
    cmp     ax, [mario_y]
    jge     ._jskip_92
    jmp     .next_enemy
._jskip_92:

    ; Stationary shell -> kick it (+400, 10-frame grace)
    cmp     byte [si+1], ESTATE_SHELL
    je      ._jskip_93
    jmp     .chk_stomp
._jskip_93:
    cmp     byte [si+3], 0
    je      ._jskip_94
    jmp     .next_enemy
._jskip_94:
    mov     byte [si+1], ESTATE_SLIDE
    mov     byte [si+3], 10
    mov     byte [stomp_grace], 10
    mov     byte [si+2], 1
    mov     ax, [mario_x]
    cmp     ax, [si+4]
    jle     .kick_score
    mov     byte [si+2], -1
.kick_score:
    push    400
    call    AddScore
    mov     ax, 1400
    mov     bl, 2
    call    PlayTone
    jmp     .next_enemy

.chk_stomp:
    ; Stomp succeeds if Mario is falling (vy >= 0) AND feet hit top of enemy
    cmp     word [mario_vy], 0
    jge     ._jskip_95
    jmp     .hurt_mario
._jskip_95:
    mov     ax, [mario_y]
    add     ax, dx
    sub     ax, 14
    cmp     ax, [si+6]
    jle     ._jskip_96
    jmp     .hurt_mario
._jskip_96:

    ; Stomp succeeded! Bounce Mario and grant 12-tick stomp grace
    mov     byte [stomp_grace], 12
    mov     word [mario_vy], STOMP_BOUNCE_FP
    mov     al, [key_state + KEY_SPACE]
    or      al, [key_state + KEY_W]
    or      al, [key_state + KEY_UP]
    jz      .stomp_pts
    mov     word [mario_vy], STOMP_HIGH_FP

.stomp_pts:
    xor     bh, bh
    mov     bl, [stomp_chain]
    cmp     bl, 10
    jge     .stomp_1up
    shl     bx, 1
    push    word [stomp_points + bx]
    call    AddScore
    inc     byte [stomp_chain]
    jmp     .stomp_transform
.stomp_1up:
    cmp     byte [mario_lives], 99
    jge     .stomp_transform
    inc     byte [mario_lives]

.stomp_transform:
    mov     ax, 1650
    mov     bl, 2
    call    PlayTone

    cmp     byte [si], ETYPE_GOOMBA
    jne     .koopa_stomped
    mov     byte [si+1], ESTATE_FLAT
    mov     byte [si+3], 18             ; ~1 second flattened display
    jmp     .next_enemy

.koopa_stomped:
    ; Koopa or sliding shell becomes stationary shell
    mov     byte [si+1], ESTATE_SHELL
    mov     byte [si+3], 12
    jmp     .next_enemy

.hurt_mario:
    ; Ignore grace ticks right after stomping or kicking a shell
    cmp     byte [stomp_grace], 0
    jne     .next_enemy
    cmp     byte [si+1], ESTATE_SLIDE
    jne     .do_hurt
    cmp     byte [si+3], 0
    jne     .next_enemy
.do_hurt:
    call    HurtMario

.next_enemy:
    add     si, ENEMY_SIZE
    dec     cx
    jz      .done
    jmp     .enemy_loop

.done:
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

; ============================================================================
; Procedure: HurtMario / TriggerDeath / TriggerWinSequence / UpdateCamera
; ============================================================================
HurtMario:
    cmp     byte [mario_invuln], 0
    je      ._jskip_97
    jmp     .done
._jskip_97:

    cmp     byte [mario_hp], 2
    jne     .kill_small

    ; Super Mario (16x24) -> shrinks to Small Mario (16x16) with ~2s invulnerability
    add     word [mario_y], GROW_DELTA_H
    mov     byte [mario_hp], 1
    mov     byte [mario_form], 0
    mov     byte [mario_invuln], 36
    mov     ax, 3000
    mov     bl, 4
    call    PlayTone
    ret

.kill_small:
    mov     byte [pit_death_flag], 0
    call    TriggerDeath
.done:
    ret

TriggerDeath:
    mov     word [state_timer], 0
    mov     byte [game_state], STATE_DYING
    mov     ax, 4500
    mov     bl, 6
    call    PlayTone
    ret

TriggerWinSequence:
    ; Award flagpole height points
    call    GetMarioHeight
    add     ax, [mario_y]
    dec     ax
    shr     ax, 4                       ; Feet row (2..8)
    cmp     ax, 2
    jge     .chk_max_row
    mov     ax, 2
.chk_max_row:
    cmp     ax, 8
    jle     .chk_r23
    mov     ax, 8

.chk_r23:
    cmp     ax, 3
    jg      .chk_r4
    push    5000
    jmp     .add_flag_pts
.chk_r4:
    cmp     ax, 4
    jne     .chk_r5
    push    2000
    jmp     .add_flag_pts
.chk_r5:
    cmp     ax, 5
    jne     .chk_r67
    push    800
    jmp     .add_flag_pts
.chk_r67:
    cmp     ax, 7
    jg      .r8
    push    400
    jmp     .add_flag_pts
.r8:
    push    100
.add_flag_pts:
    call    AddScore

    mov     word [mario_x], 110 * TILE_SIZE - 4
    mov     byte [win_phase], 0
    mov     byte [game_state], STATE_WIN_SEQ
    mov     ax, 900
    mov     bl, 6
    call    PlayTone
    ret

UpdateCamera:
    ; One-way scrolling camera: follows when screen_x > 160
    push    ax
    mov     ax, [mario_x]
    sub     ax, 160
    cmp     ax, [camera_x]
    jle     .done
    cmp     ax, MAX_CAMERA_X
    jle     .store
    mov     ax, MAX_CAMERA_X
.store:
    mov     [camera_x], ax
.done:
    pop     ax
    ret

; ============================================================================
; TILE & SCREEN RENDERERS (All Drawing Goes to Off-Screen buffer_seg)
; ============================================================================
DrawTile:
    push    ax
    push    bx
    push    cx
    push    dx

    cmp     al, TILE_EMPTY
    jne     ._jskip_98
    jmp     .done
._jskip_98:
    cmp     al, TILE_GROUND
    jne     ._jskip_99
    jmp     .t_ground
._jskip_99:
    cmp     al, TILE_BRICK
    jne     ._jskip_100
    jmp     .t_brick
._jskip_100:
    cmp     al, TILE_QBLOCK_C
    jne     ._jskip_101
    jmp     .t_qblock
._jskip_101:
    cmp     al, TILE_QBLOCK_M
    jne     ._jskip_102
    jmp     .t_qblock
._jskip_102:
    cmp     al, TILE_USED
    jne     ._jskip_103
    jmp     .t_used
._jskip_103:
    cmp     al, TILE_PIPE_TL
    jne     ._jskip_104
    jmp     .t_pipe_top
._jskip_104:
    cmp     al, TILE_PIPE_TR
    jne     ._jskip_105
    jmp     .t_pipe_top
._jskip_105:
    cmp     al, TILE_PIPE_L
    jne     ._jskip_106
    jmp     .t_pipe_body
._jskip_106:
    cmp     al, TILE_PIPE_R
    jne     ._jskip_107
    jmp     .t_pipe_body
._jskip_107:
    cmp     al, TILE_STAIR
    jne     ._jskip_108
    jmp     .t_stair
._jskip_108:
    cmp     al, TILE_COIN
    jne     ._jskip_109
    jmp     .t_coin
._jskip_109:
    cmp     al, TILE_FLAGPOLE
    jne     ._jskip_110
    jmp     .t_pole
._jskip_110:
    cmp     al, TILE_FLAGTOP
    jne     ._jskip_111
    jmp     .t_flagtop
._jskip_111:
    cmp     al, TILE_CASTLE
    jne     ._jskip_112
    jmp     .t_castle
._jskip_112:
    jmp     .done

.t_ground:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BROWN
    call    FillRect
    push    bx
    push    dx
    push    16
    push    4
    push    COL_GROUND_TOP
    call    FillRect
    jmp     .done

.t_brick:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BRICK
    call    FillRect
    ; Horizontal mortar lines
    push    bx
    push    dx
    push    16
    push    1
    push    COL_BLACK
    call    FillRect
    mov     ax, dx
    add     ax, 8
    push    bx
    push    ax
    push    16
    push    1
    push    COL_BLACK
    call    FillRect
    ; Vertical mortar joints
    mov     ax, bx
    add     ax, 7
    push    ax
    push    dx
    push    1
    push    8
    push    COL_BLACK
    call    FillRect
    mov     ax, dx
    add     ax, 8
    push    bx
    push    ax
    push    1
    push    8
    push    COL_BLACK
    call    FillRect
    jmp     .done

.t_qblock:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_QBLOCK
    call    FillRect
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BROWN
    call    DrawRectBorder
    ; Crisp '?' glyph inside block
    mov     al, '?'
    mov     cl, COL_WHITE
    add     bx, 4
    add     dx, 4
    call    DrawChar
    jmp     .done

.t_used:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_USED_BLK
    call    FillRect
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BLACK
    call    DrawRectBorder
    jmp     .done

.t_pipe_top:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_PIPE
    call    FillRect
    push    bx
    push    dx
    push    16
    push    3
    push    COL_PIPE_LIGHT
    call    FillRect
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BLACK
    call    DrawRectBorder
    jmp     .done

.t_pipe_body:
    mov     ax, bx
    inc     ax
    push    ax
    push    dx
    push    14
    push    16
    push    COL_PIPE
    call    FillRect
    mov     ax, bx
    add     ax, 2
    push    ax
    push    dx
    push    3
    push    16
    push    COL_PIPE_LIGHT
    call    FillRect
    jmp     .done

.t_stair:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_STAIR
    call    FillRect
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BLACK
    call    DrawRectBorder
    jmp     .done

.t_coin:
    push    bx
    push    dx
    push    16
    push    spr_coin
    push    02h
    call    DrawSprite
    jmp     .done

.t_pole:
    mov     ax, bx
    add     ax, 7
    push    ax
    push    dx
    push    2
    push    16
    push    COL_FLAG_POLE
    call    FillRect
    jmp     .done

.t_flagtop:
    mov     ax, bx
    add     ax, 5
    push    ax
    push    dx
    push    6
    push    6
    push    COL_GOLD
    call    FillRect
    mov     ax, bx
    sub     ax, 6
    mov     cx, dx
    add     cx, 6
    push    ax
    push    cx
    push    12
    push    8
    push    COL_WHITE
    call    FillRect
    jmp     .done

.t_castle:
    push    bx
    push    dx
    push    16
    push    16
    push    COL_CASTLE
    call    FillRect
    push    bx
    push    dx
    push    16
    push    16
    push    COL_BLACK
    call    DrawRectBorder

.done:
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

DrawHUD:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    push    es

    ; Solid black top HUD strip (y = 0..15)
    push    0
    push    0
    push    SCREEN_W
    push    HUD_HEIGHT
    push    COL_BLACK
    call    FillRect

    ; --- Row 1 (y = 1): Column Headers ---
    mov     si, str_hud_score
    mov     bx, 8
    mov     dx, 1
    mov     cl, COL_WHITE
    call    DrawString

    mov     si, str_hud_coins
    mov     bx, 68
    call    DrawString

    mov     si, str_hud_world
    mov     bx, 122
    call    DrawString

    mov     si, str_hud_time
    mov     bx, 174
    call    DrawString

    mov     si, str_hud_lives
    mov     bx, 218
    call    DrawString

    mov     si, str_hud_health
    mov     bx, 266
    call    DrawString

    ; --- Row 2 (y = 8): Live Values ---
    mov     ax, [score_lo]
    mov     dx, [score_hi]
    call    DWordToDecStr
    mov     si, num_buf
    mov     bx, 8
    mov     dx, 8
    mov     cl, COL_GOLD
    call    DrawString

    mov     al, 'X'
    mov     bx, 74
    mov     dx, 8
    mov     cl, COL_WHITE
    call    DrawChar
    xor     ah, ah
    mov     al, [mario_coins]
    call    WordToDecStr
    mov     si, num_buf + 4
    mov     bx, 82
    mov     cl, COL_GOLD
    call    DrawString

    mov     si, str_world_val
    mov     bx, 130
    mov     dx, 8
    mov     cl, COL_WHITE
    call    DrawString

    mov     ax, [game_time]
    call    WordToDecStr
    mov     cl, COL_WHITE
    cmp     word [game_time], 100
    jge     .draw_time
    test    byte [anim_tick], 04h
    jz      .draw_time
    mov     cl, COL_MARIO_RED
.draw_time:
    mov     si, num_buf + 3
    mov     bx, 178
    mov     dx, 8
    call    DrawString

    mov     al, 'X'
    mov     bx, 226
    mov     dx, 8
    mov     cl, COL_WHITE
    call    DrawChar
    xor     ah, ah
    mov     al, [mario_lives]
    call    WordToDecStr
    mov     si, num_buf + 4
    mov     bx, 234
    mov     cl, COL_GOLD
    call    DrawString

    mov     bx, 276
    mov     cl, COL_MARIO_RED
    call    DrawHeartIcon

    mov     bx, 288
    mov     cl, COL_DARK_GRAY
    cmp     byte [mario_hp], 2
    jne     .second_heart
    mov     cl, COL_MARIO_RED
.second_heart:
    call    DrawHeartIcon

    pop     es
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

DrawHeartIcon:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    push    es

    mov     es, [buffer_seg]
    mov     si, bmp_heart
    mov     dx, 8
    mov     ch, 8
.r_loop:
    mov     ax, dx
    shl     ax, 6
    mov     di, ax
    shl     ax, 2
    add     di, ax

    mov     ah, [si]
    push    bx
    mov     al, 8
.b_loop:
    test    ah, 80h
    jz      .skip
    mov     [es:di + bx], cl
.skip:
    shl     ah, 1
    inc     bx
    dec     al
    jnz     .b_loop
    pop     bx

    inc     si
    inc     dx
    dec     ch
    jz      ._jskip_113
    jmp     .r_loop
._jskip_113:

    pop     es
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

RenderPlaying:
    push    ax
    push    bx
    push    cx
    push    dx
    push    si

    ; 1. Clear buffer with Sky Blue
    mov     al, COL_SKY
    call    ClearBuffer

    ; 2. Parallax Clouds (camera_x / 2) & Hills (camera_x / 4)
    mov     ax, [camera_x]
    shr     ax, 1
    and     ax, 007Fh
    mov     bx, 32
    sub     bx, ax
    mov     cx, 4
.cloud_loop:
    push    bx
    push    32
    push    32
    push    10
    push    COL_WHITE
    call    FillRect
    mov     ax, bx
    add     ax, 6
    push    ax
    push    27
    push    20
    push    6
    push    COL_WHITE
    call    FillRect
    add     bx, 128
    dec     cx
    jz      ._lskip_114
    jmp     .cloud_loop
._lskip_114:

    mov     ax, [camera_x]
    shr     ax, 2
    and     ax, 00FFh
    mov     bx, 16
    sub     bx, ax
    mov     cx, 3
.hill_loop:
    push    bx
    push    146
    push    36
    push    14
    push    COL_HILL
    call    FillRect
    mov     ax, bx
    add     ax, 6
    push    ax
    push    140
    push    24
    push    7
    push    COL_HILL
    call    FillRect
    add     bx, 256
    dec     cx
    jz      ._lskip_115
    jmp     .hill_loop
._lskip_115:

    ; 3. Visible Tilemap (Rows 1..11, 21 columns starting at camera_x / 16)
    mov     cx, [camera_x]
    shr     cx, 4
    mov     dx, cx
    add     dx, 21
    cmp     dx, LEVEL_COLS
    jle     .col_loop
    mov     dx, LEVEL_COLS
.col_loop:
    cmp     cx, dx
    jl      ._jskip_116
    jmp     .tiles_done
._jskip_116:

    mov     bx, 1                       ; Row 1..11 (Row 0 is HUD)
.row_loop:
    cmp     bx, LEVEL_ROWS
    jl      ._jskip_117
    jmp     .next_col
._jskip_117:

    push    dx
    mov     ax, bx
    mov     dx, LEVEL_COLS
    mul     dx
    add     ax, cx
    mov     si, ax
    mov     al, [level_map + si]
    pop     dx

    cmp     al, TILE_EMPTY
    jne     ._jskip_118
    jmp     .next_row
._jskip_118:

    push    bx
    push    dx
    mov     dx, bx
    shl     dx, 4                       ; screen_y = row * 16
    mov     bx, cx
    shl     bx, 4
    sub     bx, [camera_x]              ; screen_x = col * 16 - camera_x
    call    DrawTile
    pop     dx
    pop     bx

.next_row:
    inc     bx
    jmp     .row_loop
.next_col:
    inc     cx
    jmp     .col_loop
.tiles_done:

    ; 4. Pop-Up Coin Animation (from '?' block)
    cmp     byte [pop_coin_timer], 0
    je      .draw_mush
    mov     ax, [pop_coin_x]
    sub     ax, [camera_x]
    push    ax
    push    word [pop_coin_y]
    push    16
    push    spr_coin
    push    02h
    call    DrawSprite

.draw_mush:
    ; 5. Active Mushroom Power-Up
    cmp     byte [mush_active], 1
    jne     .draw_enemies
    mov     ax, [mush_x]
    sub     ax, [camera_x]
    push    ax
    push    word [mush_y]
    push    16
    push    spr_mushroom
    push    02h
    call    DrawSprite

.draw_enemies:
    ; 6. Active Enemies (Goomba, Flat Goomba, Koopa, Shell)
    mov     si, enemies
    mov     cx, MAX_ENEMIES
.en_loop:
    cmp     byte [si], ETYPE_NONE
    jne     ._jskip_119
    jmp     .next_en
._jskip_119:

    mov     ax, [si+4]
    sub     ax, [camera_x]
    cmp     ax, -16
    jge     ._jskip_120
    jmp     .next_en
._jskip_120:
    cmp     ax, SCREEN_W
    jl      ._jskip_121
    jmp     .next_en
._jskip_121:

    mov     bx, spr_goomba
    cmp     byte [si+1], ESTATE_FLAT
    jne     .chk_koopa_spr
    mov     bx, spr_goomba_flat
    jmp     .push_en_spr
.chk_koopa_spr:
    cmp     byte [si], ETYPE_KOOPA
    jne     .push_en_spr
    mov     bx, spr_koopa
    cmp     byte [si+1], ESTATE_SHELL
    je      .use_shell_spr
    cmp     byte [si+1], ESTATE_SLIDE
    jne     .push_en_spr
.use_shell_spr:
    mov     bx, spr_shell

.push_en_spr:
    xor     dx, dx
    mov     dl, [anim_tick]
    shr     dl, 3
    and     dl, 1
    or      dl, 02h

    push    ax
    push    word [si+6]
    push    16
    push    bx
    push    dx
    call    DrawSprite

.next_en:
    add     si, ENEMY_SIZE
    dec     cx
    jz      ._lskip_122
    jmp     .en_loop
._lskip_122:

    ; 7. Mario Sprite (blinks every 2 frames during 2s invulnerability)
    cmp     byte [mario_invuln], 0
    je      .draw_mario
    test    byte [anim_tick], 02h
    jz      ._jskip_123
    jmp     .draw_bars
._jskip_123:

.draw_mario:
    call    GetMarioHeight
    mov     cx, ax                      ; SMALL_MARIO_H (16) or SUPER_MARIO_H (24)
    mov     bx, spr_super_mario
    cmp     cx, SUPER_MARIO_H
    jne     ._jskip_124
    jmp     .mario_flags
._jskip_124:

    ; Small Mario pose selection (Stand / Run / Jump)
    mov     bx, spr_mario_jump
    cmp     byte [mario_on_ground], 0
    je      .mario_flags
    mov     bx, spr_mario_stand
    cmp     word [mario_vx], 0
    je      .mario_flags
    test    byte [anim_tick], 04h
    jz      .mario_flags
    mov     bx, spr_mario_run

.mario_flags:
    xor     dx, dx
    mov     dl, 1
    sub     dl, [mario_facing]
    or      dl, 02h                     ; Clip below HUD

    mov     ax, [mario_x]
    sub     ax, [camera_x]
    push    ax
    push    word [mario_y]
    push    cx
    push    bx
    push    dx
    call    DrawSprite

.draw_bars:
    ; 8. Bottom 8-pixel black margin (y = 192..199)
    push    0
    push    192
    push    SCREEN_W
    push    8
    push    COL_BLACK
    call    FillRect

    ; 9. Top 16-pixel HUD strip
    call    DrawHUD

    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

RenderTitle:
    mov     al, COL_SKY
    call    ClearBuffer

    xor     bx, bx
.top_bricks:
    cmp     bx, SCREEN_W
    jge     .side_bricks
    mov     al, TILE_BRICK
    xor     dx, dx
    call    DrawTile
    add     bx, 16
    jmp     .top_bricks

.side_bricks:
    mov     dx, 16
.side_loop:
    cmp     dx, 176
    jge     .ground_strip
    mov     al, TILE_BRICK
    xor     bx, bx
    call    DrawTile
    mov     bx, 304
    call    DrawTile
    add     dx, 16
    jmp     .side_loop

.ground_strip:
    push    0
    push    176
    push    SCREEN_W
    push    24
    push    COL_BROWN
    call    FillRect
    push    0
    push    176
    push    SCREEN_W
    push    5
    push    COL_GROUND_TOP
    call    FillRect

    mov     si, str_big_title
    mov     bx, 74
    mov     dx, 32
    mov     cl, COL_BLACK
    call    DrawBigString

    mov     si, str_big_title
    mov     bx, 72
    mov     dx, 30
    mov     cl, COL_MARIO_RED
    call    DrawBigString

    mov     si, str_subtitle
    mov     bx, 117
    mov     dx, 55
    mov     cl, COL_BLACK
    call    DrawString

    mov     si, str_subtitle
    mov     bx, 116
    mov     dx, 54
    mov     cl, COL_WHITE
    call    DrawString

    push    96
    push    76
    push    128
    push    52
    push    COL_BLACK
    call    FillRect
    push    96
    push    76
    push    128
    push    52
    push    COL_WHITE
    call    DrawRectBorder

    mov     cl, COL_WHITE
    cmp     byte [menu_choice], 0
    jne     .draw_start_txt
    mov     al, '>'
    mov     bx, 110
    mov     dx, 88
    mov     cl, COL_GOLD
    call    DrawChar
.draw_start_txt:
    mov     si, str_menu_start
    mov     bx, 124
    mov     dx, 88
    call    DrawString

    mov     cl, COL_WHITE
    cmp     byte [menu_choice], 1
    jne     .draw_exit_txt
    mov     al, '>'
    mov     bx, 110
    mov     dx, 108
    mov     cl, COL_GOLD
    call    DrawChar
.draw_exit_txt:
    mov     si, str_menu_exit
    mov     bx, 124
    mov     dx, 108
    call    DrawString

    push    40
    push    160
    push    16
    push    spr_mario_stand
    push    00h
    call    DrawSprite

    push    264
    push    160
    push    16
    push    spr_goomba
    push    00h
    call    DrawSprite

    mov     si, str_controls
    mov     bx, 28
    mov     dx, 186
    mov     cl, COL_WHITE
    call    DrawString
    ret

RenderPaused:
    call    RenderPlaying

    push    70
    push    72
    push    180
    push    56
    push    COL_BLACK
    call    FillRect
    push    70
    push    72
    push    180
    push    56
    push    COL_WHITE
    call    DrawRectBorder

    mov     si, str_paused
    mov     bx, 116
    mov     dx, 82
    mov     cl, COL_GOLD
    call    DrawString

    mov     si, str_resume
    mov     bx, 92
    mov     dx, 100
    mov     cl, COL_WHITE
    call    DrawString

    mov     si, str_esc_title
    mov     bx, 84
    mov     dx, 114
    mov     cl, COL_LIGHT_GRAY
    call    DrawString
    ret

RenderLifeLost:
    mov     al, COL_BLACK
    call    ClearBuffer

    mov     si, str_world_intro
    mov     bx, 120
    mov     dx, 56
    mov     cl, COL_WHITE
    call    DrawString

    push    124
    push    88
    push    16
    push    spr_mario_stand
    push    00h
    call    DrawSprite

    mov     al, 'X'
    mov     bx, 152
    mov     dx, 92
    mov     cl, COL_WHITE
    call    DrawChar

    xor     ah, ah
    mov     al, [mario_lives]
    call    WordToDecStr
    mov     si, num_buf + 5
    mov     bx, 168
    mov     dx, 92
    mov     cl, COL_WHITE
    call    DrawString

    mov     si, str_lives_left
    mov     bx, 120
    mov     dx, 132
    mov     cl, COL_GOLD
    call    DrawString
    ret

RenderGameOver:
    mov     al, COL_BLACK
    call    ClearBuffer

    push    28
    push    24
    push    264
    push    152
    push    COL_MARIO_RED
    call    DrawRectBorder
    push    30
    push    26
    push    260
    push    148
    push    COL_MARIO_RED
    call    DrawRectBorder

    mov     si, str_gameover
    mov     bx, 88
    mov     dx, 46
    mov     cl, COL_MARIO_RED
    call    DrawBigString

    mov     si, str_final_lbl
    mov     bx, 84
    mov     dx, 86
    mov     cl, COL_WHITE
    call    DrawString

    mov     ax, [score_lo]
    mov     dx, [score_hi]
    call    DWordToDecStr
    mov     si, num_buf
    mov     bx, 188
    mov     dx, 86
    mov     cl, COL_GOLD
    call    DrawString

    mov     si, str_coins_lbl
    mov     bx, 84
    mov     dx, 108
    mov     cl, COL_GOLD
    call    DrawString

    xor     ah, ah
    mov     al, [mario_coins]
    call    WordToDecStr
    mov     si, num_buf + 4
    mov     bx, 136
    mov     dx, 108
    call    DrawString

    mov     si, str_time_lbl
    mov     bx, 172
    mov     dx, 108
    call    DrawString

    mov     ax, [game_time]
    call    WordToDecStr
    mov     si, num_buf + 3
    mov     bx, 216
    mov     dx, 108
    call    DrawString

    test    byte [anim_tick], 08h
    jz      .done
    mov     si, str_ent_title
    mov     bx, 60
    mov     dx, 144
    mov     cl, COL_GROUND_TOP
    call    DrawString
.done:
    ret

RenderComplete:
    mov     al, COL_NAVY
    call    ClearBuffer

    push    24
    push    18
    push    272
    push    164
    push    COL_GOLD
    call    DrawRectBorder
    push    26
    push    20
    push    268
    push    160
    push    COL_GOLD
    call    DrawRectBorder

    mov     si, str_win_title
    mov     bx, 100
    mov     dx, 32
    mov     cl, COL_GOLD
    call    DrawString

    mov     si, str_score_col
    mov     bx, 56
    mov     dx, 58
    mov     cl, COL_WHITE
    call    DrawString

    mov     ax, [score_lo]
    mov     dx, [score_hi]
    call    DWordToDecStr
    mov     si, num_buf
    mov     bx, 168
    mov     dx, 58
    call    DrawString

    mov     si, str_coins_col
    mov     bx, 56
    mov     dx, 76
    call    DrawString

    mov     al, 'X'
    mov     bx, 168
    mov     dx, 76
    call    DrawChar
    xor     ah, ah
    mov     al, [mario_coins]
    call    WordToDecStr
    mov     si, num_buf + 4
    mov     bx, 184
    mov     dx, 76
    call    DrawString

    mov     si, str_tleft_col
    mov     bx, 56
    mov     dx, 94
    call    DrawString

    mov     ax, [game_time]
    call    WordToDecStr
    mov     si, num_buf + 3
    mov     bx, 168
    mov     dx, 94
    call    DrawString

    mov     si, str_tbon_col
    mov     bx, 56
    mov     dx, 112
    call    DrawString

    mov     al, '+'
    mov     bx, 168
    mov     dx, 112
    call    DrawChar
    mov     ax, [time_bonus]
    call    WordToDecStr
    mov     si, num_buf + 1
    mov     bx, 184
    mov     dx, 112
    call    DrawString

    mov     si, str_fscore_col
    mov     bx, 56
    mov     dx, 132
    mov     cl, COL_WHITE
    call    DrawString

    mov     ax, [final_score_lo]
    mov     dx, [final_score_hi]
    call    DWordToDecStr
    mov     si, num_buf
    mov     bx, 168
    mov     dx, 132
    mov     cl, COL_GOLD
    call    DrawString

    test    byte [anim_tick], 08h
    jz      .done
    mov     si, str_press_ent
    mov     bx, 68
    mov     dx, 158
    mov     cl, COL_GROUND_TOP
    call    DrawString
.done:
    ret