#!/bin/bash

nice -19 clamdscan --multiscan --fdpass --infected /*
rc=$?

case ${rc} in
    0) echo "ClamAV found no infected files" ;;
    1) echo "ClamAV found infected files" ;;
    *) echo "clamdscan failed with exit code ${rc}" ;;
esac

exit ${rc}
