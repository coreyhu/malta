FROM python:3.10
COPY app /app
COPY dist /app/dist

RUN python3 -m pip install -U pip
RUN python3 -m pip install /app/dist/pyarrow*.whl
RUN python3 -m pip install /app/dist/malta*.whl

ENV PYTHONUNBUFFERED=1
ENV MALTA_SERVER_DATA_REPO_URI=/data/datasets

EXPOSE 8822
CMD [ "python3", "/app/malta_server.py"]
