#!/bin/bash


TG_BOT_TOKEN="TOKEN" # Токен от телеграм бота
CONTENT_DIR="/home/mikiselev/whisper/" # Путь до директории, где будут храниться загруженные файлы и файлы расшированного текста
SENDED_MESSAGES_FILE_PATH="/home/mikiselev/whisper/tg2whisper.messages" # Путь до файла с айди сообщений телеграм, которые были обработаны

# Функция для отправки ответа на сообщение
# 1 - chat_id, 2 - message_id, 3 - text
function SendReply {
    local payload
    payload=$(jq -n \
        --argjson chat_id "$1" \
        --argjson message_id "$2" \
        --arg text "$3" \
        '{
            chat_id: $chat_id,
            text: $text,
            reply_parameters: {
                message_id: $message_id
            }
        }')
    
    curl -s -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" -H "Content-Type: application/json" -d "${payload}"
    exitCode=$?

    return $exitCode
}

# Функция для транскрибации текста
# 1 - путь до файла на расшифровку, 2 - путь до директории для сохранения
# Возвращает расшифрованный текст
function WhisperTranscribe {
    /home/mikiselev/.local/bin/whisper "${1}" --model small -o "${2}" -f txt > /dev/null
    fileExtension=$(echo ${1} | sed 's/\./ /g' | awk '{print $2}')
    parsedFilePath=$(echo ${1} | sed "s/${fileExtension}/txt/g")
    cat "${parsedFilePath}" | grep -v "WEBVTT"
}

getMessages=$(curl -s "https://api.telegram.org/bot${TG_BOT_TOKEN}/getUpdates" -H "Content-Type: application/json" | jq -r '.result' )
messagesCount=$(echo $getMessages | jq 'length')

# Цикл для парсинга сообщений
for ((i=0; i < $messagesCount; i++ )); do
    echo "СТАРТ ПАРСИНГА СООБЩЕНИЯ"
    msgUpdateId=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].update_id')
    msgChatId=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.chat.id')
    msgId=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.message_id')
    voiceMsgType=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.voice')
    videoMsgType=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.video_note')
    messageIdentificator="${msgChatId}${msgId}"

    # Пропуск элемента, если нет аудио или видео сообщения
    echo "ПРОВЕРКА НАЛИЧИЯ АУДИО ИЛИ ВИДЕО СООБЩЕНИЯ"
    if [[ "$voiceMsgType" == "null" ]] && [[ "$videoMsgType" == "null" ]]; then
        echo "ПРОПУСК СООБЩЕНИЯ"
        continue
    fi

    if grep -Fx -- "${messageIdentificator}" "${SENDED_MESSAGES_FILE_PATH}"; then
	    echo "УЖЕ ПАРСИЛИ"
        continue
    fi

    echo "НЕ ПРОПУСКАЕМ СООБЩЕНИЕ"

    # Проверка типа контента
    file_id=""
    filePath=""

    if [[ "$voiceMsgType" != "null" ]]; then
        file_id=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.voice.file_id')
    elif [[ "$videoMsgType" != "null" ]]; then
        file_id=$(echo $getMessages | jq -r --argjson i "$i" '.[$i].message.video_note.file_id')
    fi

    filePath=$(curl -s -X GET "https://api.telegram.org/bot${TG_BOT_TOKEN}/getFile" -d "file_id=${file_id}" | jq -r '.result.file_path')
    fileNameParsed=$(echo $filePath | sed 's/\// /g' | awk '{print $2}')
    fullFileName="${file_id}_${fileNameParsed}"
    fullFilePath="${CONTENT_DIR}${fullFileName}"
    
    # Загрузка файла
    curl -s -X GET "https://api.telegram.org/file/bot${TG_BOT_TOKEN}/${filePath}" -o "${fullFilePath}"

    parsedText=$(WhisperTranscribe "${fullFilePath}" "${CONTENT_DIR}")

    SendReply ${msgChatId} ${msgId} "${parsedText}"

    msgSendExitCode=$?

    # Если сообщение было успешно отправлено, то записываем его ID в файл
    if [[ $msgSendExitCode -eq 0 ]]; then
	    echo "${messageIdentificator}" >> "${SENDED_MESSAGES_FILE_PATH}"
    fi
done
