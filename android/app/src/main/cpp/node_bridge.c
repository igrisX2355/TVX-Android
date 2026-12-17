#include <jni.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

typedef int (*node_start_fn)(int, char**);

typedef struct {
  char* script;
  char* runtime_dir;
  char* token;
} node_args;

static void* run_node(void* value) {
  node_args* args = (node_args*)value;
  setenv("HOME", args->runtime_dir, 1);
  setenv("TMPDIR", args->runtime_dir, 1);
  setenv("TVX_NODE_DIR", args->runtime_dir, 1);
  setenv("TVX_NODE_TOKEN", args->token, 1);
  void* library = dlopen("libnode.so", RTLD_NOW | RTLD_GLOBAL);
  if (library != NULL) {
    node_start_fn start = (node_start_fn)dlsym(library, "_ZN4node5StartEiPPc");
    if (start != NULL) {
      char* argv[] = {"node", args->script, NULL};
      __android_log_print(ANDROID_LOG_INFO, "DukaNode", "Starting embedded Node runtime");
      int code = start(2, argv);
      __android_log_print(ANDROID_LOG_ERROR, "DukaNode", "Node runtime exited with code %d", code);
    } else {
      __android_log_print(ANDROID_LOG_ERROR, "DukaNode", "Cannot resolve node::Start: %s", dlerror());
    }
  } else {
    __android_log_print(ANDROID_LOG_ERROR, "DukaNode", "Cannot load libnode.so: %s", dlerror());
  }
  free(args->script);
  free(args->runtime_dir);
  free(args->token);
  free(args);
  return NULL;
}

static char* copy_string(JNIEnv* env, jstring input) {
  const char* chars = (*env)->GetStringUTFChars(env, input, NULL);
  if (chars == NULL) return NULL;
  char* copy = strdup(chars);
  (*env)->ReleaseStringUTFChars(env, input, chars);
  return copy;
}

JNIEXPORT void JNICALL
Java_local_tvx_tvx_1pro_DukaNodePlugin_startNode(JNIEnv* env, jobject instance,
                                                jstring script,
                                                jstring runtime_dir,
                                                jstring token) {
  (void)instance;
  node_args* args = (node_args*)calloc(1, sizeof(node_args));
  if (args == NULL) return;
  args->script = copy_string(env, script);
  args->runtime_dir = copy_string(env, runtime_dir);
  args->token = copy_string(env, token);
  if (args->script == NULL || args->runtime_dir == NULL || args->token == NULL) {
    free(args->script);
    free(args->runtime_dir);
    free(args->token);
    free(args);
    return;
  }
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstacksize(&attributes, 16 * 1024 * 1024);
  pthread_t thread;
  if (pthread_create(&thread, &attributes, run_node, args) == 0) {
    pthread_detach(thread);
  } else {
    free(args->script);
    free(args->runtime_dir);
    free(args->token);
    free(args);
  }
  pthread_attr_destroy(&attributes);
}
