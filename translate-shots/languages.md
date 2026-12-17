# Translate: which languages work

Run on the Mac Studio, 2026-12-17, branch `claude/project-thread-m8il26`. Speech by macOS `say` (a synthetic voice, so real speakers will differ), transcribed with `holdfn transcribe` (Parakeet v3, the default). Translation with HoldFn's own model, TranslateGemma 4B Q4_K_M via llama.cpp (Metal). The model file was already in the page cache, so "run 1" includes loading the model into a fresh process (~0.25 s) but not reading 2.5 GB from disk; the very first run after the download took 4.95 s.

Guard column: what HoldFn would type. "Typed as spoken · …" means TranslateGuard refused the translation and the original text is typed.

## A) Speech in (Parakeet v3)

| Lang | Voice | Said | Parakeet transcript |
|---|---|---|---|
| de | Anna | Bitte verschieb das Meeting mit Anna auf Donnerstag um 15 Uhr, nicht Freitag; das Budget beträgt 4.500 Euro. | Bitte verschiebt das Meeting mit Anna auf Donnerstag um 15 Uhr, nicht Freitag, das Budget beträgt 4.500 Euro. |
| fr | Thomas | Merci de déplacer la réunion avec Anna à jeudi à 15 heures, pas vendredi ; le budget est de 4 500 euros. | Merci de déplacer la réunion avec Anna à jeudi à 15h, pas vendredi, le budget est de 4500 euros. |
| es | Mónica | Por favor, mueve la reunión con Anna al jueves a las 3 de la tarde, no al viernes; el presupuesto es de 4500 euros. | Por favor, mueve la reunión con Ana al jueves a las 3 de la tarde, no al viernes, el presupuesto es de 4.500 euros. |
| it | Alice | Per favore, sposta la riunione con Anna a giovedì alle 15, non venerdì; il budget è di 4.500 euro. | Per favore, sposta la riunione con Anna giovedì alle 15, non venerdì, il budget è di 4.500 euro. |
| pt | Joana | Por favor, muda a reunião com a Anna para quinta-feira às 15 horas, não sexta; o orçamento é de 4500 euros. | Por favor, muda a reunião com a Ana para quinta-feira às 15 horas, não sexta. O orçamento é de 4.500 euros. |
| nl | Xander | Verplaats de vergadering met Anna naar donderdag om 15 uur, niet vrijdag; het budget is 4500 euro. | Verplaatst de vergadering met Anna na donderdag om 15 uur, niet vrijdag, het budget is 4500 euro. |
| pl | Zosia | Proszę przenieść spotkanie z Anną na czwartek na 15:00, nie na piątek; budżet wynosi 4500 euro. | Proszę przenieść spotkanie z ranną na czwartek na 15.0, nie na piątek. Budżet wynosi 4500 euro. |
| sv | Alva | Flytta mötet med Anna till torsdag klockan 15, inte fredag; budgeten är 4 500 euro. | Flytta mötet med Anna till torsdag klockan 15. Inte fredag. Budgeten är 4500 euro. |
| cs | Zuzana | Přesuňte prosím schůzku s Annou na čtvrtek v 15 hodin, ne na pátek; rozpočet je 4 500 eur. | Přesuňte prosím z chůzku s anou na čtvrtek v 15 hodin, ne na pátek, rozpočet je 4500 eur. |
| uk | Lesya | Будь ласка, перенесіть зустріч з Анною на четвер о 15:00, не на п'ятницю; бюджет становить 4500 євро. | Будь ласка, перенесіть зустріч з Аною на четвер о п'ятнадцять годин, не на татницю бюджет становить 4 тисячі п'ятсот євро. |
| ru | Milena | Пожалуйста, перенесите встречу с Анной на четверг на 15:00, не на пятницу; бюджет составляет 4500 евро. | Пожалуйста, перенесите встречу с Анной на четверг на 15 часов, ноль минут, не на пятницу. Бюджет составляет 4500 евро. |
| en | Samantha | Please move the meeting with Anna to Thursday at 3 pm, not Friday; the budget is 4,500 euros. | Please move the meeting with Anna to Thursday at 3 p.m., not Friday, the budget is €4,500. |
| ja | Kyoko | アンナとの会議を金曜日ではなく木曜日の午後3時に移動してください。予算は4500ユーロです。 | Anna Tonokaigyo, kin yobideva naku mokuyobi no gogo sanjini, idosh tekudasai, yosanva yongsengo hyakuyurodes. |
| zh | Tingting | 请把和安娜的会议改到星期四下午三点，不是星期五；预算是4500欧元。 | Qingba h and Nada Hui Yi Gai Dao Sing Chi Shawu Sandien, Bushi Sing Chi Wu, Yi Swan Shiangwu Bai O Yuan. |

Not tried for speech: da, tr, ko have voices but were not in the requested list; Parakeet v3 covers 25 European languages, so ja and zh are controls (it writes romanised gibberish).

## B) English out (the fixed sentence)

Source: Please move the meeting with Anna to Thursday at 3 pm, not Friday; the budget is 4,500 euros.

| Lang | Model output | Run 1 / 2 / 3 (one process) | What HoldFn types (guard) |
|---|---|---|---|
| de | Bitte verschieben Sie das Treffen mit Anna auf Donnerstag um 15 Uhr, nicht auf Freitag; das Budget beträgt 4.500 Euro. | 1 0.52s 2 0.26s 3 0.25s | typed: translation |
| fr | Veuillez reporter la réunion avec Anna au jeudi à 15h, et non vendredi ; le budget est de 4 500 euros. | 1 0.49s 2 0.26s 3 0.25s | typed: translation |
| es | Por favor, reubiquen la reunión con Anna para el jueves a las 3 de la tarde, no para el viernes; el presupuesto es de 4.500 euros. | 1 0.54s 2 0.30s 3 0.29s | typed: translation |
| it | Per favore, spostate l'incontro con Anna a giovedì alle 15:00, non a venerdì; il budget è di 4.500 euro. | 1 0.54s 2 0.30s 3 0.30s | typed: translation |
| pt | Por favor, mova a reunião com Anna para quinta-feira, às 15h, e não para sexta-feira; o orçamento é de 4.500 euros. | 1 0.54s 2 0.30s 3 0.30s | typed: translation |
| nl | Graag de vergadering met Anna verplaatsen naar donderdag om 15:00 uur, niet op vrijdag; het budget is 4.500 euro. | 1 0.54s 2 0.30s 3 0.30s | typed: translation |
| pl | Proszę przesunąć spotkanie z Anną na czwartek o godzinie 15:00, a nie na piątek; budżet wynosi 4 500 euro. | 1 0.57s 2 0.33s 3 0.33s | typed: translation |
| sv | Vänligen flytta mötet med Anna till torsdag kl. 15:00, inte fredag; budgeten är 4 500 euro. | 1 0.52s 2 0.28s 3 0.28s | typed: translation |
| da | Venligst flyt mødet med Anna til torsdag kl. 15:00, ikke fredag; budgettet er 4.500 euro. | 1 0.52s 2 0.28s 3 0.28s | typed: translation |
| cs | Prosím, přesuněte schůzku s Annou na čtvrtek ve 15:00, nikoli na pátek; rozpočet je 4 500 eur. | 1 0.58s 2 0.34s 3 0.34s | typed: translation |
| tr | Lütfen Anna ile yapılacak toplantıyı, Cuma yerine Perşembe öğleden sonra 3'te düzenleyin; bütçe 4.500 eurodur. | 1 0.52s 2 0.28s 3 0.28s | typed: translation |
| uk | Будь ласка, перенесіть зустріч з Анною на четвер о 15:00, а не на п'ятницю; бюджет становить 4 500 євро. | 1 0.58s 2 0.34s 3 0.34s | typed: translation |
| ja | アンナとの会議を、金曜日の午後ではなく、木曜日の午後3時に変更してください。予算は4,500ユーロです。 | 1 0.50s 2 0.26s 3 0.25s | typed: translation |
| zh-Hans | 请将与安娜的会议安排到周四下午3点，而不是周五；预算为4,500欧元。 | 1 0.47s 2 0.23s 3 0.23s | typed: translation |
| ko | 안나와의 회의는 금요일이 아닌 목요일 오후 3시로 변경해주시기 바랍니다. 예산은 4,500유로입니다. | 1 0.52s 2 0.28s 3 0.27s | typed: translation |

zh-CN was requested; the picker offers Chinese (Simplified), code zh-Hans, which is what ran.

## C) Back into English (from the Parakeet transcripts in A)

| From | Model output | Time | What HoldFn types (guard) |
|---|---|---|---|
| de | Please reschedule the meeting with Anna to Thursday at 3 PM, not Friday. The budget is 4,500 Euros. | 0.46s | typed: translation |
| fr | Thank you for rescheduling the meeting with Anna to Thursday at 3:00 PM, not Friday. The budget is 4,500 euros. | 0.50s | typed: translation |
| es | Please reschedule the meeting with Ana to Thursday at 3 PM, not Friday. The budget is 4,500 euros. | 0.47s | typed: translation |
| it | Please, reschedule the meeting with Anna for Thursday at 3 PM, not Friday, and the budget is €4,500. | 0.47s | typed: translation |
| pt | Please reschedule the meeting with Ana to Thursday at 3 PM, not Friday. The budget is 4,500 euros. | 0.46s | typed: translation |
| nl | If the meeting with Anna is moved from Thursday to after 3 PM, not Friday, the budget remains at 4500 euros. | 0.48s | typed: translation |
| pl | Please move the meeting from the morning to Thursday at 15:00, not Friday. The budget is 4500 euros. | 0.49s | · Typed as spoken · the translation dropped 15.0 Proszę przenieść spotkanie z ranną na czwartek na 15.0, nie na piątek. Budżet wynosi 4500 euro. |
| sv | Reschedule the meeting with Anna to Thursday at 3 PM. Not Friday. The budget is 4500 euros. | 0.46s | typed: translation |
| cs | Please reschedule the meeting with Ana from Thursday at 3:00 PM to Friday at 3:00 PM, not Friday. The budget remains at 4500 euros. | 0.54s | typed: translation |
| uk | Please reschedule the meeting with Anna to Thursday at 3:00 PM. The budget for the project is 4,500 euros. | 0.48s | · Typed as spoken · the translation dropped 4 Будь ласка, перенесіть зустріч з Аною на четвер о п'ятнадцять годин, не на татницю бюджет становить 4 тисячі п'ятсот євро. |
| ru | Please reschedule the meeting with Anna to Thursday at 3:00 PM, not Friday. The budget is 4500 euros. | 0.48s | typed: translation |
| en | Please reschedule the meeting with Anna to Thursday at 3 p.m., not Friday. The budget is €4,500. | 0.47s | typed as it is: already English (no model asked) |
| ja | Anna Tonokaigyo, a 40-year-old woman, has been working as a teacher for 20 years. | 0.47s | typed: translation |
| zh | Qingba and Nada Hui Yi Gai Dao Sing Chi Shawu Sandien, Bushi Sing Chi Wu, and Yi Swan Shiangwu Bai O Yuan. | 0.50s | · Typed as spoken · the translation lost a “not” Qingba h and Nada Hui Yi Gai Dao Sing Chi Shawu Sandien, Bushi Sing Chi Wu, Yi Swan Shiangwu Bai O Yuan. |

## Notes (facts, not judgement)

- The guard first refused every 3 pm → 15:00 translation (it wanted the digit 3). Fixed on this branch: "3 pm" / "3:00 PM" and 15 count as the same number, both ways. Tables B and C show the guard after that fix.
- C nl and C cs: Parakeet misheard (nl "na" for "naar", cs "z chůzku" for "schůzku"), and the translations follow the mishearing. The guard checks numbers, names, addresses and "not", not meaning, so these would be typed.
- C uk: Parakeet wrote the numbers as words ("4 тисячі п'ятсот"), the guard sees 4 and not 4500, so it types as spoken. C pl: Parakeet wrote "15.0".
- C ja / C zh: Parakeet produced romanised gibberish; the ja one was "translated" into an invented sentence the guard cannot catch (no numbers or names in the source).
