"""Your own key, from the environment: SWOOP_API_KEY (and SWOOP_BASE_URL for another server)."""
import os
from openai import OpenAI
def client(): return OpenAI(base_url=os.environ.get("SWOOP_BASE_URL", "https://openrouter.ai/api/v1/"), api_key=os.environ["SWOOP_API_KEY"])
