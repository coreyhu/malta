import os
import importlib.metadata
from dotenv import load_dotenv

load_dotenv()

__version__ = importlib.metadata.version("malta")

import os

DATA_SERVER_HOST = os.getenv("MALTA_SERVER_HOST", "localhost")
DATA_SERVER_PORT = os.getenv("MALTA_SERVER_PORT", 8822)
DATA_REPO_URI = os.getenv("MALTA_SERVER_DATA_REPO_URI", "~/.malta/data_dir/")
