FROM python:3.8
COPY app /app
RUN python -m pip install -U pip
RUN python -m pip install app/dist/*.whl
ENV MALTA_SERVER_DATA_REPO_URI=/data/datasets

EXPOSE 8822
CMD [ "python", "./app/malta_server.py"]
