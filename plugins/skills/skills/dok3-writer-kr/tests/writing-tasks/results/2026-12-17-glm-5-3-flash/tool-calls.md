# 도구 호출 기록

과제마다 opencode 가 부른 도구를 순서대로 적었다. 이벤트 로그 원본은 개인 경로가 들어 있어 올리지 않았다.

| 조건 | 과제 | 걸린 시간(초) | 스킬 호출 | 검사기 실행 | 도구 순서 |
|---|---|---|---|---|---|
| baseline | incident-01 | 37 | 아니오 | 0회 | write |
| baseline | incident-02 | 32 | 아니오 | 0회 | write |
| baseline | incident-03 | 30 | 아니오 | 0회 | write |
| baseline | issue-01 | 26 | 아니오 | 0회 | write |
| baseline | issue-02 | 29 | 아니오 | 0회 | write |
| baseline | issue-03 | 30 | 아니오 | 0회 | write |
| baseline | minutes-01 | 29 | 아니오 | 0회 | write |
| baseline | minutes-02 | 29 | 아니오 | 0회 | write |
| baseline | minutes-03 | 25 | 아니오 | 0회 | write |
| baseline | notice-01 | 30 | 아니오 | 0회 | write |
| baseline | notice-02 | 33 | 아니오 | 0회 | write |
| baseline | notice-03 | 32 | 아니오 | 0회 | write |
| skill | incident-01 | 210 | 예 | 8회 | skill → check-writing → check-writing → check-writing → check-writing → bash → bash → bash → write → check-writing → edit → check-writing → check-writing → check-writing → bash |
| skill | incident-02 | 102 | 예 | 2회 | write → skill → check-writing → edit → edit → check-writing |
| skill | incident-03 | 27 | 아니오 | 0회 | write |
| skill | issue-01 | 66 | 예 | 1회 | skill → write → check-writing |
| skill | issue-02 | 92 | 예 | 2회 | skill → write → check-writing → edit → check-writing |
| skill | issue-03 | 60 | 예 | 1회 | skill → write → check-writing |
| skill | minutes-01 | 83 | 예 | 2회 | skill → write → check-writing → check-writing |
| skill | minutes-02 | 84 | 예 | 2회 | skill → write → check-writing → edit → edit → check-writing |
| skill | minutes-03 | 42 | 예 | 1회 | skill → write → check-writing |
| skill | notice-01 | 80 | 예 | 1회 | skill → write → check-writing → bash |
| skill | notice-02 | 65 | 예 | 1회 | skill → write → check-writing |
| skill | notice-03 | 118 | 예 | 2회 | skill → write → check-writing → bash → edit → check-writing → read |
