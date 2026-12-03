# Super Mario Engine

## Project Overview

Super Mario Engine is a 16-bit platform game developed using x86 Assembly Language (NASM). This project is part of the EL2003 Computer Organization and Assembly Language course at FAST National University of Computer and Emerging Sciences, Chiniot-Faisalabad Campus.

The game is designed to recreate a classic Super Mario-style platform game. It uses VGA Mode 13h for graphics and is designed to run in DOSBox.

## Technologies Used

- x86 Assembly Language (16-bit)
- NASM Assembler
- DOSBox
- VGA Mode 13h
- Real Mode Programming

## Project Features

The source code defines the following game features and states:

- Mario movement and jumping
- Small Mario and Super Mario forms
- Game state management
- Keyboard input handling
- Scoring, coins, health and lives
- Enemies and power-ups
- Level scrolling
- Title, pause and game-over screens
- Debug controls

## Project Files

| File Name | Description |
|---|---|
| `project.asm` | Main Assembly Language source code |
| `MARIO.COM` | Compiled game executable |

## Build Instructions

Make sure NASM is installed and available in your command line.

Open the terminal in the project directory and execute:

```bash
nasm -f bin project.asm -o MARIO.COM
```

This command assembles the source code and generates the `MARIO.COM` executable.

## Run Instructions

1. Open DOSBox.
2. Mount the directory containing the project files.

```text
mount c c:\your\project\folder
```

3. Switch to the C drive.

```text
c:
```

4. Execute the game.

```text
MARIO.COM
```

Replace the example directory with the actual location of the project.

## Keyboard Controls

| Key | Action |
|---|---|
| Left Arrow | Move Mario left |
| Right Arrow | Move Mario right |
| Space | Jump |
| Left Shift | Run |
| P | Pause / Resume |
| Esc | Exit / Return to title |
| F1 | Debug: Set time to 5 seconds |
| F2 | Debug: Set coins to 99 |
| F3 | Debug: Toggle Super Mario |

## Game States

The source code defines the following game states:

1. Title
2. Playing
3. Paused
4. Dying
5. Life Lost
6. Win Sequence
7. Level Complete
8. Game Over
9. Exit

## Memory Management

The program uses a 16-bit `.COM` executable structure with `ORG 100h`.

VGA Mode 13h video memory is accessed through segment `A000h`. The program uses 16-bit registers and defines screen dimensions of 320 × 200 pixels.

The final memory-buffer allocation and level-map arrangement are subject to verification against the complete implementation.

## Team Members

This project was completed collaboratively by the following three team members:

Name	              Roll Number
Zain Ul Abideen	    F24-0756
Talha Ch	          F24-0725
Mahnoor	            F24-0664

All three team members worked collaboratively on the project. Everyone participated in the overall development, coding, implementation, testing, debugging and documentation of the Super Mario Engine.

## Known Limitations

The final limitations will be identified and documented after testing the complete game against the project requirements.

## Course Information

**Course:** EL2003 – Computer Organization and Assembly Language

**Project Title:** Super Mario Engine

**University:** FAST National University of Computer and Emerging Sciences

**Campus:** Chiniot-Faisalabad Campus


**Academic Session:** Fall 2026
