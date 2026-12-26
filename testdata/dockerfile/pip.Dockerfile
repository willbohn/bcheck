FROM python:3.12-slim
RUN pip install requests
RUN pip3 install --no-cache-dir requests
ENV PIP_NO_CACHE_DIR=1
RUN python3 -m pip install requests
