import axios from 'axios';
import { APP_BASE_URL } from 'widget/helpers/constants';
import { rewriteAttachmentHost } from 'shared/helpers/attachmentHost';

export const API = axios.create({
  baseURL: APP_BASE_URL,
  withCredentials: false,
});

API.interceptors.response.use(response => {
  response.data = rewriteAttachmentHost(response.data);
  return response;
});

export const setHeader = (value, key = 'X-Auth-Token') => {
  API.defaults.headers.common[key] = value;
};

export const removeHeader = key => {
  delete API.defaults.headers.common[key];
};
