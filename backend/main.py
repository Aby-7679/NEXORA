import os
from typing import Any
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field
from openai import OpenAI

app = FastAPI(title="NEXORA AI Gateway")
client = OpenAI(api_key=os.environ.get("OPENAI_API_KEY")) if os.environ.get("OPENAI_API_KEY") else None

class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=4000)
    context: dict[str, Any] = {}

@app.get("/health")
def health():
    return {"status": "ok", "ai_configured": client is not None}

@app.post("/assistant")
def assistant(req: ChatRequest):
    if client is None:
        raise HTTPException(503, "AI provider is not configured on the server.")
    system = ("You are NEXORA, a student productivity assistant. Give concise help. "
              "Never claim to have changed app data. For changes, return a proposed action "
              "and ask the client to confirm. Never return SQL or executable code.")
    try:
        result = client.chat.completions.create(
            model=os.environ.get("NEXORA_MODEL", "gpt-4o-mini"),
            messages=[{"role":"system","content":system},
                      {"role":"user","content":f"Context: {req.context}\nRequest: {req.message}"}],
            temperature=0.3)
        return {"reply": result.choices[0].message.content or ""}
    except Exception as exc:
        raise HTTPException(502, f"AI provider request failed: {type(exc).__name__}")
