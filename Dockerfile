FROM python:3.8
ADD app /
RUN python -m pip install app/build/*.whl
EXPOSE 8822
CMD [ "python", "./app/malta_server.py"]