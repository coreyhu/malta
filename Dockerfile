FROM python:3.8
ADD app/ /
RUN python -m pip install '.'
EXPOSE 8822
CMD [ "python", "./malta_server.py"]