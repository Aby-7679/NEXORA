# Optional AI gateway
Install with `pip install -r requirements.txt`, set OPENAI_API_KEY in the server environment,
then run `uvicorn main:app --host 0.0.0.0 --port 8000`.
Never place the API key in Flutter source or the APK. This gateway is a scaffold and is not
yet wired into the Flutter chat interface; the included assistant uses offline commands.
