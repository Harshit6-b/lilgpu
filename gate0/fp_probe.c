// Small general FP32 kernels used to inspect the real A32/VFP instruction set.
float dot4(const float *a, const float *b) {
    float sum = 0.0f;
    for (int i = 0; i < 4; ++i) sum += a[i] * b[i];
    return sum;
}

void axpy4(float *y, const float *x, float alpha) {
    for (int i = 0; i < 4; ++i) y[i] = alpha * x[i] + y[i];
}
