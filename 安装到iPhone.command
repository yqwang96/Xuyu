#!/bin/bash
set -u
cd "$(dirname "$0")" || exit 1
/usr/bin/python3 Tools/phone.py --install
result=$?
if test -t 0; then
    read -r -p "按回车关闭此窗口。" answer
fi
exit "$result"
