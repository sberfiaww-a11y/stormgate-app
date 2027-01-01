#pragma once

#include <string>

// Системный прокси текущего пользователя. Прежние настройки сохраняются до изменения и возвращаются при любом
// завершении. Если компьютер выключили вместе с помощником, их вернёт запись RunOnce при следующем входе в Windows.

// Включает прокси server для текущего пользователя.
bool EnableProxy(const std::wstring& server, const std::wstring& bypass);

// Возвращает прежние настройки, если действует именно наш прокси. Повторный вызов ничего не меняет.
// false means the old backup still needs repair; do not enable a new proxy over it.
bool RestoreProxy();
