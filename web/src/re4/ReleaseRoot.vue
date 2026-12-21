<script setup lang="ts">
import { provide, shallowRef } from 'vue';
import { useAvm } from '../useAvm';
import { avmKey } from '../avm';
import Re4App from './Re4App.vue';

const helpOpen = shallowRef(false);
const avm = useAvm(helpOpen);
provide(avmKey, { ...avm, helpOpen });
</script>

<template>
  <Re4App />
</template>
