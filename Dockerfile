FROM python:3.8
COPY app /app
RUN python -m pip install -U pip
RUN echo $(ls /app)
RUN python -m pip install app/whl_build/*.whl
EXPOSE 8822
CMD [ "python", "./app/malta_server.py"]