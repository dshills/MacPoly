// Optional TLS 1.3 server for the macOS system Python when its ssl module
// cannot negotiate TLS 1.3. OpenSSL reads and writes the accepted socket
// directly. The caller retains ownership of the file descriptor.
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <sys/socket.h>
#include <sys/time.h>

static const char context_type[] = "metal_tls.context";
static const char connection_type[] = "metal_tls.connection";

static void free_context(PyObject *capsule) {
    SSL_CTX_free(PyCapsule_GetPointer(capsule, context_type));
}

static void free_connection(PyObject *capsule) {
    SSL_free(PyCapsule_GetPointer(capsule, connection_type));
}

static PyObject *context(PyObject *self, PyObject *args) {
    (void)self;
    const char *cert, *key, *peer;
    if (!PyArg_ParseTuple(args, "sss", &cert, &key, &peer)) return NULL;
    SSL_CTX *ctx = SSL_CTX_new(TLS_server_method());
    if (!ctx || !SSL_CTX_set_min_proto_version(ctx, TLS1_3_VERSION)
        || !SSL_CTX_use_certificate_chain_file(ctx, cert)
        || !SSL_CTX_use_PrivateKey_file(ctx, key, SSL_FILETYPE_PEM)
        || !SSL_CTX_check_private_key(ctx)
        || !SSL_CTX_load_verify_locations(ctx, peer, NULL)) {
        SSL_CTX_free(ctx);
        return PyErr_Format(PyExc_OSError, "Cannot initialize the worker TLS identity");
    }
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT, NULL);
    SSL_CTX_set_num_tickets(ctx, 0);
    PyObject *result = PyCapsule_New(ctx, context_type, free_context);
    if (!result) SSL_CTX_free(ctx);
    return result;
}

static PyObject *accept_pinned(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *context_capsule;
    int fd;
    const char *pin;
    Py_ssize_t pin_size;
    if (!PyArg_ParseTuple(args, "Oiy#", &context_capsule, &fd, &pin, &pin_size)) return NULL;
    SSL_CTX *ctx = PyCapsule_GetPointer(context_capsule, context_type);
    if (!ctx) return NULL;
    struct timeval timeout = { .tv_sec = 10 };
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout))
        || setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)))
        return PyErr_SetFromErrno(PyExc_OSError);

    SSL *tls = SSL_new(ctx);
    int ok = tls && SSL_set_fd(tls, fd);
    if (ok) {
        Py_BEGIN_ALLOW_THREADS
        ERR_clear_error();
        ok = SSL_accept(tls) == 1 && SSL_get_verify_result(tls) == X509_V_OK;
        Py_END_ALLOW_THREADS
    }
    X509 *cert = ok ? SSL_get0_peer_certificate(tls) : NULL;
    unsigned char *der = NULL;
    int size = cert ? i2d_X509(cert, &der) : -1;
    ok = size > 0 && size == pin_size && memcmp(der, pin, size) == 0;
    OPENSSL_free(der);
    if (!ok) {
        SSL_free(tls);
        return PyErr_Format(PyExc_OSError, "Unpaired coordinator or TLS handshake failure");
    }
    PyObject *result = PyCapsule_New(tls, connection_type, free_connection);
    if (!result) SSL_free(tls);
    return result;
}

static PyObject *read_into(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *connection;
    Py_buffer output;
    if (!PyArg_ParseTuple(args, "Ow*", &connection, &output)) return NULL;
    SSL *tls = PyCapsule_GetPointer(connection, connection_type);
    if (!tls) {
        PyBuffer_Release(&output);
        return NULL;
    }
    size_t size = 0;
    int ok;
    Py_BEGIN_ALLOW_THREADS
    ERR_clear_error();
    ok = SSL_read_ex(tls, output.buf, output.len, &size);
    if (!ok && SSL_get_error(tls, ok) == SSL_ERROR_ZERO_RETURN) ok = 1;
    Py_END_ALLOW_THREADS
    PyBuffer_Release(&output);
    if (!ok) return PyErr_Format(PyExc_OSError, "Worker TLS read failed");
    return PyLong_FromSize_t(size);
}

static PyObject *send_all(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *connection;
    const char *data;
    Py_ssize_t length;
    if (!PyArg_ParseTuple(args, "Oy#", &connection, &data, &length)) return NULL;
    SSL *tls = PyCapsule_GetPointer(connection, connection_type);
    if (!tls) return NULL;
    size_t sent = 0;
    int ok;
    Py_BEGIN_ALLOW_THREADS
    ERR_clear_error();
    ok = SSL_write_ex(tls, data, length, &sent);
    Py_END_ALLOW_THREADS
    if (!ok || sent != (size_t)length) return PyErr_Format(PyExc_OSError, "Worker TLS write failed");
    Py_RETURN_NONE;
}

static PyObject *finish(PyObject *self, PyObject *connection) {
    (void)self;
    SSL *tls = PyCapsule_GetPointer(connection, connection_type);
    if (!tls) return NULL;
    Py_BEGIN_ALLOW_THREADS
    SSL_shutdown(tls);
    Py_END_ALLOW_THREADS
    Py_RETURN_NONE;
}

static PyMethodDef methods[] = {
    {"context", context, METH_VARARGS, NULL},
    {"accept_pinned", accept_pinned, METH_VARARGS, NULL},
    {"read_into", read_into, METH_VARARGS, NULL},
    {"send_all", send_all, METH_VARARGS, NULL},
    {"finish", finish, METH_O, NULL},
    {NULL, NULL, 0, NULL}
};

static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT,
    .m_name = "metal_tls", .m_size = -1, .m_methods = methods
};

PyMODINIT_FUNC PyInit_metal_tls(void) {
    return PyModule_Create(&module);
}
