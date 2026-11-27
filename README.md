<p align="center"><img src="media/banner.png" alt="ForeverTank: The Tank's Toolkit" width="800"></p>

# ForeverTank

A tank toolkit for **World of Warcraft: Forever**.

## Features (in progress)

- **Threat bars**: one bar per mob, showing your threat %, how far ahead of the next-highest party member you are, and who has aggro when it isn't you. Click a bar to target that mob.
- **Pull timer**: one-click 5s, 10s, 15s and 20s countdowns, a custom time you set yourself, and a cancel button.
- **Auto-marker**: puts a skull (or any marker you choose) on your target while in combat. It can be turned off.

## Install (development)

```powershell
git clone https://github.com/curtiswellborn/forever-tank.git ForeverTank
cd ForeverTank
pwsh -File scripts/fetch-libs.ps1
```

Put the `ForeverTank` folder in `World of Warcraft\_forever_\Interface\AddOns\`, or link it there with a junction.

## License

[GPL-3.0](LICENSE)
