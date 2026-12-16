ARG BUILD_FROM
FROM $BUILD_FROM
RUN apk add --no-cache openssh-client
COPY integrations /integrations
COPY bridges /bridges
COPY run.sh bridge.sh bridge_install.sh /
RUN chmod a+x /run.sh
CMD [ "/run.sh" ]
